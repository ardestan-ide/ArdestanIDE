/// Subpatch expansion and live-object filtering for sketch generation.
///
/// The front end of the pipeline documented in `generator.dart`:
/// circular-reference checking (`ARPatchCircularReferenceChecker`),
/// subpatch inlining through `inlet`/`outlet` objects with `$0`/`$1`/...
/// argument substitution (`ARSubpatchInstance.expandSubpatches`), then
/// live-object filtering and instance renaming
/// (`ArdestanSourceCodeGenerator.buildModel`). [ExpandedBox],
/// [ExpandedConnection] and [ExpandedPatch] are internal to `lib/src`;
/// `generator.dart` re-exports only the exceptions and [checkCircular].
library;

import 'class_database.dart';
import 'errors.dart';
import 'model.dart';
import 'symbol_table.dart';

/// Port of `ARPatchCircularReferenceException`. A user error in
/// the error policy: the patch structure must be fixed.
class ArPatchCircularReferenceException implements Exception, ArdestanError {
  ArPatchCircularReferenceException(
      this.patchName, this.subpatchName, this.circularReferencePath);

  /// Name of the patch that contains the offending reference.
  final String patchName;

  /// Name of the subpatch that closes the circle.
  final String subpatchName;

  /// Path of subpatch names from the root down to [patchName].
  final List<String> circularReferencePath;

  @override
  ArdestanErrorCategory get category => ArdestanErrorCategory.userError;

  @override
  String get message => 'the patch "$patchName" causes a circular reference to '
      '"$subpatchName" '
      '(path: ${[...circularReferencePath, subpatchName].join(' -> ')})';

  @override
  String? get path => patchName;

  @override
  Object? get cause => null;

  @override
  String? get nextAction =>
      'Remove the circular subpatch reference and build again.';

  @override
  String? get detail => null;

  @override
  String toString() => 'ArPatchCircularReferenceException: $message';
}

/// Port of `ARPatchExpansionFailedException`. A user error in
/// the error policy: the patch wiring must be fixed.
class ArPatchExpansionFailedException implements Exception, ArdestanError {
  ArPatchExpansionFailedException(this.message, this.patchName);

  @override
  final String message;
  final String patchName;

  @override
  ArdestanErrorCategory get category => ArdestanErrorCategory.userError;

  @override
  String? get path => patchName;

  @override
  Object? get cause => null;

  @override
  String? get nextAction =>
      'Fix the subpatch inlet/outlet wiring and build again.';

  @override
  String? get detail => null;

  @override
  String toString() => 'ArPatchExpansionFailedException: $message';
}

/// Checks the subpatch graph reachable from [program] for circular
/// references (port of `ARPatchCircularReferenceChecker`).
///
/// A subpatch is an instance whose class name is a key of [subpatches]
/// (and which is valid, matching Java's `updateContainedSubpatches`).
/// Throws [ArPatchCircularReferenceException] if a subpatch (transitively)
/// contains itself. The root [program] is unnamed, so -- as with a Java
/// help file -- its own name is not seeded into the path; a subpatch that
/// contains itself is still caught when the traversal reaches it.
void checkCircular(ArProgram program, Map<String, ArProgram> subpatches) =>
    _checkCircular(program, subpatches);

/// Maximum subpatch nesting depth. Deeper nesting is a user
/// error, not a stack overflow (audit M5: a chain of ~6000
/// nested subpatches threw a raw [StackOverflowError]).
const int maxSubpatchDepth = 100;

void _checkCircular(ArProgram program, Map<String, ArProgram> subpatches) {
  // Iterative DFS with colours: a subpatch reachable by several
  // paths (diamond) is checked once, so the check stays linear
  // in the size of the subpatch graph.
  final done = <String>{};
  final path = <String>[];
  final onPath = <String>{};

  Set<String> containedOf(ArProgram patch) => {
        for (final i in patch.instances)
          if (i.valid && subpatches.containsKey(i.className)) i.className,
      };

  // Stack frames: (patch name, contained names still to visit).
  final stack = <(String, Iterator<String>)>[
    ('', containedOf(program).iterator),
  ];
  while (stack.isNotEmpty) {
    final (patchName, contained) = stack.last;
    if (!contained.moveNext()) {
      stack.removeLast();
      if (patchName.isNotEmpty) {
        path.removeLast();
        onPath.remove(patchName);
        done.add(patchName);
      }
      continue;
    }
    final name = contained.current;
    if (onPath.contains(name)) {
      throw ArPatchCircularReferenceException(patchName, name, [...path]);
    }
    if (done.contains(name)) continue;
    if (path.length >= maxSubpatchDepth) {
      throw ArdestanPatchException(
          'Subpatch nesting is too deep: more than $maxSubpatchDepth '
          'levels (at "$name"). The build process was aborted.',
          path: name,
          nextAction: 'Flatten the subpatch nesting, then build again.');
    }
    path.add(name);
    onPath.add(name);
    stack.add((name, containedOf(subpatches[name]!).iterator));
  }
}

// --------------------------------------------------------------------
// Subpatch expansion (ARSubpatchInstance)
// --------------------------------------------------------------------

/// A mutable box during expansion. Identity matters (Java works on
/// ObjectBox identity; instance names may collide across subpatches).
/// Cap on the total number of boxes materialised by subpatch
/// expansion. Diamond nesting (each subpatch containing two of
/// the next) otherwise expands exponentially -- 2^depth boxes,
/// even when everything is unconnected and ultimately dropped
/// (audit M5). The framework itself supports at most 1024 live
/// objects, so this leaves generous headroom for unconnected
/// scratch objects inside subpatches.
const int maxExpandedBoxes = 16384;

/// Cap on the total number of connections materialised by
/// subpatch expansion. Rewiring a cord between two subpatches is
/// a cross product of their outlet/inlet objects, so the box cap
/// alone does not bound it: two subpatches holding 1500 outlet
/// objects numbered 0 and 1500 inlet objects numbered 0 (3000
/// boxes) expand one cord into 2.25 million connections, and at
/// the box cap the count reaches tens of millions -- memory
/// exhaustion before the live-patch validation (1024
/// connections) ever runs. Same headroom as [maxExpandedBoxes].
const int maxExpandedConnections = 16384;

ExpandedPatch expandProgram(
    ArProgram program, Map<String, ArProgram> subpatches) {
  final patch = ExpandedPatch.fromProgram(program);
  final budget = _ExpansionBudget();
  _expandSubpatches(patch, subpatches, 0, budget);
  return patch;
}

class _ExpansionBudget {
  int boxes = 0;
  int connections = 0;

  void addBoxes(int count, String subpatchName) {
    boxes += count;
    if (boxes > maxExpandedBoxes) {
      throw ArdestanPatchException(
          'The patch expands to too many objects: subpatch '
          '"$subpatchName" takes the total past $maxExpandedBoxes '
          'expanded objects (deeply or repeatedly nested '
          'subpatches). The build process was aborted.',
          path: subpatchName,
          nextAction: 'Reduce the subpatch nesting or reuse, '
              'then build again.');
    }
  }

  /// Charges [count] connections about to be materialised
  /// (checked before the cross product is built, so the count
  /// itself cannot exhaust memory first).
  void addConnections(int count, String subpatchName) {
    connections += count;
    if (connections > maxExpandedConnections) {
      throw ArdestanPatchException(
          'The patch expands to too many connections: subpatch '
          '"$subpatchName" takes the total past '
          '$maxExpandedConnections expanded connections (many '
          'inlet/outlet objects with the same number multiply '
          'every cord between subpatches). The build process '
          'was aborted.',
          path: subpatchName,
          nextAction: 'Reduce the number of same-numbered '
              'inlet/outlet objects, then build again.');
    }
  }
}

void _expandSubpatches(ExpandedPatch patch, Map<String, ArProgram> subpatches,
    int depth, _ExpansionBudget budget) {
  if (depth > maxSubpatchDepth) {
    throw ArdestanPatchException(
        'Subpatch nesting is too deep: more than $maxSubpatchDepth '
        'levels. The build process was aborted.',
        nextAction: 'Flatten the subpatch nesting, then build again.');
  }
  // Instantiate every subpatch in this patch, removing the subpatch box.
  final subpatchToInstance = <ExpandedBox, ExpandedPatch>{};
  final remaining = <ExpandedBox>[];
  for (final box in patch.boxes) {
    // Ignore invalid objects (Java expandSubpatches).
    if (!box.valid || !subpatches.containsKey(box.className)) {
      remaining.add(box);
      continue;
    }
    if (box.argValues.length > 8) {
      // $0..$7 are the subpatch parameters (MAX_MAX_ARG_NUM);
      // the editor's checkArguments caps the count at 8, and a
      // crafted valid=true box must not bypass it at build time.
      throw ArdestanPatchException(
          'Subpatch "${box.className}" (${box.instanceName}) has '
          '${box.argValues.length} arguments; at most 8 '
          '(\$0..\$7) are supported. The build process was aborted.',
          path: box.instanceName,
          nextAction: 'Remove the extra arguments, then build again.');
    }
    final instance = ExpandedPatch.fromProgram(subpatches[box.className]!);
    budget.addBoxes(instance.boxes.length, box.className);
    budget.addConnections(instance.connections.length, box.className);
    instance.applyArguments(box.argValues);
    _expandSubpatches(instance, subpatches, depth + 1, budget);
    subpatchToInstance[box] = instance;
    // The subpatch box itself is removed.
  }
  patch.boxes
    ..clear()
    ..addAll(remaining);
  if (subpatchToInstance.isEmpty) return;

  // Replace connections to/from subpatches, rewiring through the
  // inlet/outlet objects inside them (which remain as real objects).
  final newConnections = <ExpandedConnection>[];
  final keptConnections = <ExpandedConnection>[];
  for (final c in patch.connections) {
    final srcInstance = subpatchToInstance[c.src];
    final dstInstance = subpatchToInstance[c.dst];
    if (srcInstance != null) {
      final outlets = srcInstance.outlets(c.outletNo);
      if (outlets == null) {
        throw ArPatchExpansionFailedException(
            'The subpatch "${c.src.className}" has no outlet object '
            'numbered ${c.outletNo}.',
            c.src.className);
      }
      if (dstInstance == null) {
        budget.addConnections(outlets.length, c.src.className);
        for (final outlet in outlets) {
          newConnections.add(ExpandedConnection(outlet, 0, c.dst, c.inletNo));
        }
      } else {
        final inlets = dstInstance.inlets(c.inletNo);
        if (inlets == null) {
          throw ArPatchExpansionFailedException(
              'The subpatch "${c.dst.className}" has no inlet object '
              'numbered ${c.inletNo}.',
              c.dst.className);
        }
        budget.addConnections(
            outlets.length * inlets.length, c.src.className);
        for (final outlet in outlets) {
          for (final inlet in inlets) {
            newConnections.add(ExpandedConnection(outlet, 0, inlet, 0));
          }
        }
      }
      // Original connection removed.
    } else if (dstInstance != null) {
      final inlets = dstInstance.inlets(c.inletNo);
      if (inlets == null) {
        throw ArPatchExpansionFailedException(
            'The subpatch "${c.dst.className}" has no inlet object '
            'numbered ${c.inletNo}.',
            c.dst.className);
      }
      budget.addConnections(inlets.length, c.dst.className);
      for (final inlet in inlets) {
        newConnections.add(ExpandedConnection(c.src, c.outletNo, inlet, 0));
      }
      // Original connection removed.
    } else {
      keptConnections.add(c);
    }
  }
  patch.connections
    ..clear()
    ..addAll(keptConnections)
    ..addAll(newConnections);

  // Add all objects and connections from inside the subpatches.
  for (final subpatch in subpatchToInstance.values) {
    patch.boxes.addAll(subpatch.boxes);
    patch.connections.addAll(subpatch.connections);
  }
}

// --------------------------------------------------------------------
// Live-object filtering (ArdestanSourceCodeGenerator.buildModel)
// --------------------------------------------------------------------

LiveModel buildLiveModel(ArClassDatabase classDb, ExpandedPatch patch) {
  // Which boxes can be live: both endpoints of every connection,
  // plus alwaysIncludeInBuild objects. Class info is only
  // resolved for boxes that can actually be live, so a valid
  // unconnected box of an unknown class is dropped like any
  // other unconnected box instead of throwing (audit M3).
  final connected = <ExpandedBox>{
    for (final c in patch.connections) ...[c.src, c.dst],
  };
  final liveBoxes = <ExpandedBox>{};
  for (final b in patch.boxes) {
    if (!b.valid) {
      // An invalid connected object used to vanish silently --
      // taking the whole patch with it when it was the only
      // connection -- with no diagnostic (audit M3). That is a
      // user error naming the object, per ERROR-HANDLING.md's
      // no-silent-swallow rule. An invalid *unconnected* box is
      // scratch work and is still dropped quietly, as in Java.
      if (connected.contains(b)) {
        throw ArdestanPatchException(
            'Invalid object "${b.instanceName}" (${b.className}) is '
            'connected; building would silently drop it and its '
            'cords. The build process was aborted.',
            path: b.instanceName,
            nextAction: 'Fix or delete the "${b.className}" object, '
                'then build again.');
      }
      continue;
    }
    final info = classDb[b.className];
    if (info == null) {
      if (connected.contains(b)) _classInfoOf(classDb, b); // throws
      continue;
    }
    if (connected.contains(b) || info.alwaysIncludeInBuild) {
      // The stored `valid` flag is not trusted at build time:
      // re-check the arguments (after $n substitution) so a
      // hand-edited patch cannot smuggle in arguments the box
      // check would have rejected (audit M2/M6).
      if (!info.checkArguments(b.argValues)) {
        throw ArdestanPatchException(
            'Invalid arguments for object "${b.instanceName}" '
            '(${b.className}): '
            '${info.errorFor(b.argValues) ?? 'invalid arguments'} '
            'The build process was aborted.',
            path: b.instanceName,
            nextAction: 'Fix the "${b.className}" object, '
                'then build again.');
      }
      liveBoxes.add(b);
    }
  }
  final validConnections = <ExpandedConnection>[
    for (final c in patch.connections)
      if (liveBoxes.contains(c.src) && liveBoxes.contains(c.dst)) c,
  ];

  _validateLivePatch(classDb, liveBoxes, validConnections);

  // Rename live boxes className_seq (Java generateInstanceName), in
  // patch order (Java: HashSet order -- see the library comment
  // in generator.dart).
  final nameGen = InstanceNameGenerator();
  final instances = <LiveInstance>[];
  final boxToInstance = <ExpandedBox, LiveInstance>{};
  for (final b in patch.boxes) {
    if (!liveBoxes.contains(b)) continue;
    final inst = LiveInstance(
      instanceName: nameGen.generateInstanceName(b.className),
      classInfo: _classInfoOf(classDb, b),
      argValues: [...b.argValues],
      numOfInletsStored: b.numOfInlets,
      valid: b.valid,
    );
    instances.add(inst);
    boxToInstance[b] = inst;
  }
  final connections = <LiveConnection>[
    for (final c in validConnections)
      LiveConnection(boxToInstance[c.src]!.instanceName, c.outletNo,
          boxToInstance[c.dst]!.instanceName, c.inletNo),
  ];
  return LiveModel(instances, connections);
}

/// Validates the live patch against what the framework can
/// represent. None of this was checked before: duplicate cords were
/// emitted twice (the destination triggered twice per message),
/// out-of-range or negative port numbers truncated/wrapped in the
/// C++ bitfields (`outlet_no:3`, `dest_obj_id:10`, `inlet_no:3`,
/// `connection_id:10`, `num_of_connections:6` in `Ardestan.h`) or
/// failed to compile, and an oversized patch silently wrapped its
/// object/connection ids. All of these are user errors naming the
/// offending connection or the exceeded limit.
void _validateLivePatch(ArClassDatabase classDb, Set<ExpandedBox> liveBoxes,
    List<ExpandedConnection> connections) {
  // Framework limits: 10-bit object/connection ids, 6-bit
  // per-object connection count (Ardestan.h).
  const maxLiveObjects = 1024;
  const maxConnections = 1024;
  const maxCordsPerObject = 63;
  // outlet_no/inlet_no are 3-bit fields.
  const maxPortNo = 7;

  String describe(ExpandedConnection c) =>
      '${c.src.instanceName} (${c.src.className}) outlet ${c.outletNo} -> '
      '${c.dst.instanceName} (${c.dst.className}) inlet ${c.inletNo}';

  if (liveBoxes.length > maxLiveObjects) {
    throw ArdestanPatchException(
        'The patch is too large: ${liveBoxes.length} live objects, '
        'but the framework supports at most $maxLiveObjects objects.',
        nextAction: 'Remove objects or split the patch into '
            'subpatches on separate boards, then build again.');
  }
  if (connections.length > maxConnections) {
    throw ArdestanPatchException(
        'The patch is too large: ${connections.length} connections, '
        'but the framework supports at most $maxConnections '
        'connections.',
        nextAction: 'Remove connections, then build again.');
  }

  final seen = <(ExpandedBox, int, ExpandedBox, int)>{};
  final cordsPerObject = <ExpandedBox, int>{};
  for (final c in connections) {
    if (!seen.add((c.src, c.outletNo, c.dst, c.inletNo))) {
      throw ArdestanPatchException(
          'Duplicate connection: ${describe(c)} appears more than '
          'once; the destination would be triggered twice per '
          'message.',
          path: c.src.instanceName,
          nextAction: 'Delete the duplicate cord, then build again.');
    }
    final numOutlets =
        _classInfoOf(classDb, c.src).numOutletsFor(c.src.argValues);
    if (c.outletNo < 0 || c.outletNo >= numOutlets || c.outletNo > maxPortNo) {
      throw ArdestanPatchException(
          'Connection out of range: ${describe(c)}, but '
          '"${c.src.instanceName}" (${c.src.className}) has '
          '$numOutlets outlet(s).',
          path: c.src.instanceName,
          nextAction: 'Reconnect the cord to an existing outlet, '
              'then build again.');
    }
    final numInlets =
        _classInfoOf(classDb, c.dst).numInletsFor(c.dst.argValues);
    if (c.inletNo < 0 || c.inletNo >= numInlets || c.inletNo > maxPortNo) {
      throw ArdestanPatchException(
          'Connection out of range: ${describe(c)}, but '
          '"${c.dst.instanceName}" (${c.dst.className}) has '
          '$numInlets inlet(s).',
          path: c.dst.instanceName,
          nextAction: 'Reconnect the cord to an existing inlet, '
              'then build again.');
    }
    final cords = (cordsPerObject[c.src] ?? 0) + 1;
    cordsPerObject[c.src] = cords;
    if (cords > maxCordsPerObject) {
      throw ArdestanPatchException(
          'Too many connections from one object: '
          '"${c.src.instanceName}" (${c.src.className}) has more '
          'than $maxCordsPerObject outgoing cords, but the '
          'framework supports at most $maxCordsPerObject per object.',
          path: c.src.instanceName,
          nextAction: 'Route some cords through another object, '
              'then build again.');
    }
  }
}

ArClassInfo _classInfoOf(ArClassDatabase classDb, ExpandedBox box) {
  final info = classDb[box.className];
  if (info == null) {
    throw ArdestanPatchException(
        'Unknown object class "${box.className}" (instance '
        '"${box.instanceName}"): not in the class database and not a '
        'subpatch. In the Java IDE such a box is invalid and excluded; '
        'here it is an error rather than a silently dropped object.',
        path: box.instanceName,
        nextAction: 'Fix or delete the "${box.className}" object, '
            'then build again.');
  }
  return info;
}

// ----------------------------------------------------------------------
// Internal expansion/model types
// ----------------------------------------------------------------------

/// A box in a patch being expanded (Java ObjectBox, reduced to what
/// generation needs). Arguments are mutable for `$n` substitution.
class ExpandedBox {
  ExpandedBox({
    required this.instanceName,
    required this.className,
    required this.argValues,
    required this.numOfInlets,
    required this.valid,
  });

  final String instanceName;
  final String className;
  final List<String> argValues;
  final int numOfInlets;
  final bool valid;
}

/// A connection between two [ExpandedBox]es during expansion.
class ExpandedConnection {
  ExpandedConnection(this.src, this.outletNo, this.dst, this.inletNo);
  final ExpandedBox src;
  final int outletNo;
  final ExpandedBox dst;
  final int inletNo;
}

/// A patch being expanded (Java ARSubpatchInstance).
class ExpandedPatch {
  ExpandedPatch(this.boxes, this.connections)
      : _ownBoxes = Set<ExpandedBox>.of(boxes);

  /// Boxes that belong directly to this patch, as opposed to boxes
  /// merged in from nested subpatches during expansion. Java
  /// populates its inlet/outlet maps in the `ARSubpatchInstance`
  /// constructor, before nested expansion, so only direct
  /// inlet/outlet objects are this patch's ports. Searching all
  /// [boxes] instead also matches a nested subpatch's inlet/outlet
  /// objects (same numbers), duplicating every cord to/from a
  /// doubly-nested subpatch (the destination then triggers twice
  /// per message).
  final Set<ExpandedBox> _ownBoxes;

  factory ExpandedPatch.fromProgram(ArProgram program) {
    final byName = <String, ExpandedBox>{};
    final boxes = <ExpandedBox>[];
    for (final i in program.instances) {
      if (i.instanceName.isEmpty) {
        // Connections reference instances by name; an empty name
        // is indistinguishable from a missing reference (Java's
        // generator likewise rejects a live object with no name).
        // Non-empty names are never emitted into the sketch --
        // live boxes are renamed className_seq -- so unusual
        // names (spaces, digits, Japanese) are harmless keys.
        throw ArdestanPatchException(
            'Invalid patch: an object (${i.className}) has no '
            'instance name.',
            nextAction: 'Fix or delete the object, then build again.');
      }
      if (byName.containsKey(i.instanceName)) {
        throw ArdestanPatchException(
            'Duplicate instance name "${i.instanceName}" in one patch; '
            'connections would be ambiguous.',
            path: i.instanceName);
      }
      final box = ExpandedBox(
        instanceName: i.instanceName,
        className: i.className,
        argValues: [...i.argValues],
        numOfInlets: i.numOfInlets,
        valid: i.valid,
      );
      byName[i.instanceName] = box;
      boxes.add(box);
    }
    final connections = <ExpandedConnection>[];
    for (final c in program.connections) {
      final src = byName[c.src];
      final dst = byName[c.dest];
      if (src == null || dst == null) {
        throw ArdestanPatchException(
            'Connection ${c.src}:${c.outletNo} -> ${c.dest}:${c.inletNo} '
            'references a non-existent instance.');
      }
      connections.add(ExpandedConnection(src, c.outletNo, dst, c.inletNo));
    }
    return ExpandedPatch(boxes, connections);
  }

  final List<ExpandedBox> boxes;
  final List<ExpandedConnection> connections;

  /// Java `applyArgumentsToObjects`: replace `$n` arguments with the
  /// subpatch instance's arguments (`0` when out of range).
  void applyArguments(List<String> arguments) {
    for (final box in boxes) {
      for (var i = 0; i < box.argValues.length; i++) {
        final index = _patchArgIndex(box.argValues[i]);
        if (index < 0) continue;
        box.argValues[i] = index >= arguments.length ? '0' : arguments[index];
      }
    }
  }

  static int _patchArgIndex(String value) {
    if (!value.startsWith(r'$')) return -1;
    return int.tryParse(value.substring(1)) ?? -1;
  }

  /// Inlet objects numbered [no], or null if there are none (Java
  /// `getInlets` returns null; the caller turns that into an error).
  List<ExpandedBox>? inlets(int no) =>
      _iolets(ArgType.inletObjectClassName, no);

  List<ExpandedBox>? outlets(int no) =>
      _iolets(ArgType.outletObjectClassName, no);

  List<ExpandedBox>? _iolets(String className, int no) {
    final result = <ExpandedBox>[
      for (final box in boxes)
        if (_ownBoxes.contains(box) &&
            ioletNumberOf(box.className, box.valid, box.argValues) == no &&
            box.className.trim() == className)
          box,
    ];
    return result.isEmpty ? null : result;
  }
}

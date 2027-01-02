# Qwen UI check (local Ollama)

Send one Ardestan screenshot + a short visual checklist to a local Ollama
vision model and get one machine-readable PASS/FAIL JSON line back.
Stdlib-only Python 3 — nothing to `pip install`.

Defaults: host `http://localhost:11434`, model `qwen3-vl:8b-instruct`
(override with `--host` / `--model`).

## Prerequisite (on the PC with the GPU)

```bat
ollama pull qwen3-vl:8b-instruct
ollama serve
python tool\qwen_ui_check\qwen_ui_check.py --check-server
```

`--check-server` prints whether the model is present (`model_present`).

Note: on the development PC, `python` on PATH is the Microsoft Store stub
(exit 9009); use the real interpreter instead, e.g.
`C:\ProgramData\anaconda3\python.exe tool\qwen_ui_check\qwen_ui_check.py ...`.
Verified 2027-01-02: normal screenshot PASS x2, canvas-black broken
screenshot correctly FAIL with per-check split; a near-black crash-dialog
screenshot degenerates to one check, so the harness retries once and then
the missing=FAIL fail-safe applies (no false PASS).

## Use

```bat
python tool\qwen_ui_check\qwen_ui_check.py shot.png --checklist tool\qwen_ui_check\examples\ardestan_main.txt
python tool\qwen_ui_check\qwen_ui_check.py shot.png --check "toolbar visible" --check "no error dialog"
```

Checklist file: `.txt` = one check per line (`#` comments allowed), or
`.json` = `{"checks": [{"id": "toolbar", "text": "..."}]}`
(see `examples/`). Keep checks short, visual, and unambiguous — the model
is told `PASS only if clearly true, else FAIL`.

Output (stdout, one JSON object):

```json
{"verdict": "FAIL", "checks": [{"id": "c1", "result": "PASS", "note": "visible"}, {"id": "c2", "result": "FAIL", "note": "not seen"}], "model": "qwen3-vl:8b-instruct", "image": "shot.png"}
```

Exit code: `0` PASS · `1` FAIL · `2` ERROR (usage / Ollama unreachable /
unparseable reply, with `{"verdict": "ERROR", "error": "..."}`).
A check the model omits or answers unclearly counts as FAIL (`no verdict`),
never silently PASS.

## Token economy

- Terse fixed prompt (~50 tokens) + checklist lines only; JSON-only reply.
- `temperature: 0`, `format: "json"`, `num_predict` capped at
  `40 + 28 × checks` (override `--num-predict`).
- If Pillow happens to be installed, images wider than `--max-width`
  (default 1280) are downscaled to JPEG q80 before sending; without
  Pillow the file is sent as-is. Crop screenshots to the region under
  test when you can — image size dominates cost/latency.
- One screenshot per run by design; batch by looping in the caller so a
  failure names its screenshot.

## Offline / dry-run (no GPU, no Ollama)

```bat
python tool\qwen_ui_check\qwen_ui_check.py shot.png --check "toolbar visible" --dry-run
python tool\qwen_ui_check\qwen_ui_check.py shot.png --check "toolbar visible" --mock pass
```

`--dry-run` prints host/model/prompt/size summary (never image data) and
makes no network call. `--mock pass|fail|garbage` feeds a simulated reply
through the same parser. Full offline tests (incl. a mock Ollama HTTP
server exercising the real request path):

```bat
cd tool\qwen_ui_check && python -m unittest test_qwen_ui_check -v
```

## Limits

A vision-model verdict is a smoke check, not proof: it can miss small
text, subtle alignment, and exact colours. Use it to catch blank windows,
error dialogs, missing panels, mojibake — then eyeball anything it flags
(and spot-check PASSes). `--timeout` defaults to 180 s for cold model load.

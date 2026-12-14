# Vendored headers for the Blue v2 engine

These are public C headers for libraries Zerm already links statically through the sherpa-onnx XCFrameworks. They're checked in so that the app and CI compile without sherpa-onnx's intermediate build folders.

| Header | Library | Version | License |
|---|---|---|---|
| `onnxruntime_c_api.h`, `onnxruntime_ep_c_api.h`, `onnxruntime_error_code.h` | ONNX Runtime | 1.28.2, the version sherpa-onnx v1.13.8 links | MIT, Copyright (c) Microsoft Corporation |
| `espeak-ng/speak_lib.h` | eSpeak NG, the csukuangfj fork | commit ed530aa113046142eb5115cf2fc9157854d0ffe1, the version sherpa-onnx links | GPL-3.0-or-later |

Update these whenever `SHERPA_COMMIT` in the Makefile changes the linked versions.

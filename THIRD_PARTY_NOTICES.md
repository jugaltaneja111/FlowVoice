# Third-party notices

## OpenWhispr

FlowVoice adapts MIT-licensed native iOS patterns from [OpenWhispr](https://github.com/OpenWhispr/openwhispr), including:

- Keyboard microphone capture through a hidden `WKWebView` (`WebAudioCapture.swift`)
- Space bar trackpad (`TrackpadModel.swift`) and measurements of Apple's keyboard
- SwiftUI `Link` / `OpenURLAction` handoff for opening the containing app from a keyboard extension
- On-device Apple Foundation Models cleanup (`DirectAppleCleanup.swift`, `AppleLLMModule.swift`)

MIT License

Copyright (c) 2024 OpenWhispr Team

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

## ios-keyboard-dictation

OpenWhispr's `WebAudioCapture.swift` is itself adapted from [stephancill/ios-keyboard-dictation](https://github.com/stephancill/ios-keyboard-dictation).

MIT License. Copyright (c) 2026 Stephan Cilliers.

Permission is hereby granted, free of charge, to any person obtaining a copy of this
software and associated documentation files (the "Software"), to deal in the Software
without restriction, including without limitation the rights to use, copy, modify, merge,
publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons
to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or
substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED,
INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR
PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE
FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR
OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
DEALINGS IN THE SOFTWARE.

## Speaker labels on Windows

The Windows installer includes two models that tell voices apart:

- [pyannote segmentation 3.0](https://huggingface.co/pyannote/segmentation-3.0), converted by [sherpa-onnx](https://huggingface.co/csukuangfj/sherpa-onnx-pyannote-segmentation-3-0). MIT License. Copyright (c) 2022 CNRS. The licence text is the MIT text above.
- [CAM++ from 3D-Speaker](https://github.com/modelscope/3D-Speaker), converted by [sherpa-onnx](https://huggingface.co/csukuangfj/speaker-embedding-models). [Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0).

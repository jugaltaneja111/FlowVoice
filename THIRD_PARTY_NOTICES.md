# Third-party notices

## OpenWhispr

FlowVoice adapts MIT-licensed native iOS patterns from [OpenWhispr](https://github.com/OpenWhispr/openwhispr), including:

- Keyboard microphone capture through a hidden `WKWebView` (`WebAudioCapture.swift`)
- Space bar trackpad (`TrackpadModel.swift`) and measurements of Apple's keyboard
- Drawing the emoji keys in a web view (`KeyboardEmojiPanel.swift`)
- Finding the app the keyboard was used in, and links back to it (`ReturnToApp.swift`)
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

## Offline speech on iPhone and iPad

The app includes [FluidAudio](https://github.com/FluidInference/FluidAudio) 0.18.8 by FluidInference, under the [Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0).

It also includes [TinyASR](https://github.com/dkaraush/tinyasr), built from source by `scripts/get-tinyasr.sh`, under the [Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0). FlowVoice adds one function to it, in `scripts/tinyasr`, and includes its paragraph model, tinypar.

The rules for “Scratch that” follow [PitchFlow](https://github.com/pitchfloworg/pitchflow), MIT License, Copyright (c) 2026 PitchFlow Contributors. The licence text is the MIT text above.

Speech models are downloaded only when they are chosen:

- [TinyASR's models](https://huggingface.co/TelegramMessenger/TinyASR) for the languages that are chosen and its language detector, under the Apache License 2.0. They were trained mainly on [YODAS v3](https://huggingface.co/datasets/espnet/yodas3) (CC BY 3.0). With them comes [Silero VAD](https://github.com/snakers4/silero-vad), MIT License, Copyright (c) 2020-present Silero Team. The licence text is the MIT text above.
- [NVIDIA Nemotron 3.5 ASR 0.6B](https://huggingface.co/nvidia/nemotron-3.5-asr-streaming-0.6b) in the [Core ML conversion by FluidInference](https://huggingface.co/FluidInference/Nemotron-3.5-ASR-Streaming-Multilingual-0.6b-CoreML), under [OpenMDW 1.1](https://openmdw.ai/license/1-1/).

The Windows models are listed in [Windows/README.md](Windows/README.md#model-storage).

## Speaker labels on Windows

The Windows installer includes two models that tell voices apart:

- [pyannote segmentation 3.0](https://huggingface.co/pyannote/segmentation-3.0), converted by [sherpa-onnx](https://huggingface.co/csukuangfj/sherpa-onnx-pyannote-segmentation-3-0). MIT License. Copyright (c) 2022 CNRS. The licence text is the MIT text above.
- [CAM++ from 3D-Speaker](https://github.com/modelscope/3D-Speaker), converted by [sherpa-onnx](https://huggingface.co/csukuangfj/speaker-embedding-models). [Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0).

## Android

The Android app includes [TinyASR](https://github.com/dkaraush/tinyasr) and [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) 1.13.8, both under the [Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0), and [ONNX Runtime](https://github.com/microsoft/onnxruntime) under the MIT License, Copyright (c) Microsoft Corporation. Kotlin, AndroidX, Jetpack Compose, OkHttp and Okio are under the Apache License 2.0.

Offline speech models are downloaded only when they are chosen: TinyASR's (Apache License 2.0, trained mainly on [YODAS v3](https://huggingface.co/datasets/espnet/yodas3), CC BY 3.0), [Silero VAD](https://github.com/snakers4/silero-vad) (MIT License, Copyright (c) 2020-present Silero Team) and NVIDIA Nemotron 3.5 under OpenMDW 1.1. The full texts are in the app under Settings, Licences.

## Emoji names and order

The iPhone keyboard includes emoji data and English CLDR annotations from [Unicode](https://www.unicode.org).

NOTICE TO USER: Carefully read the following legal agreement. BY
DOWNLOADING, INSTALLING, COPYING OR OTHERWISE USING DATA FILES, AND/OR
SOFTWARE, YOU UNEQUIVOCALLY ACCEPT, AND AGREE TO BE BOUND BY, ALL OF THE
TERMS AND CONDITIONS OF THIS AGREEMENT. IF YOU DO NOT AGREE, DO NOT
DOWNLOAD, INSTALL, COPY, DISTRIBUTE OR USE THE DATA FILES OR SOFTWARE.

Permission is hereby granted, free of charge, to any person obtaining a
copy of data files and any associated documentation (the "Data Files") or
software and any associated documentation (the "Software") to deal in the
Data Files or Software without restriction, including without limitation
the rights to use, copy, modify, merge, publish, distribute, and/or sell
copies of the Data Files or Software, and to permit persons to whom the
Data Files or Software are furnished to do so, provided that either (a)
this copyright and permission notice appear with all copies of the Data
Files or Software, or (b) this copyright and permission notice appear in
associated Documentation.

THE DATA FILES AND SOFTWARE ARE PROVIDED "AS IS", WITHOUT WARRANTY OF ANY
KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT OF
THIRD PARTY RIGHTS.

IN NO EVENT SHALL THE COPYRIGHT HOLDER OR HOLDERS INCLUDED IN THIS NOTICE
BE LIABLE FOR ANY CLAIM, OR ANY SPECIAL INDIRECT OR CONSEQUENTIAL DAMAGES,
OR ANY DAMAGES WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS,
WHETHER IN AN ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION,
ARISING OUT OF OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THE DATA
FILES OR SOFTWARE.

Except as contained in this notice, the name of a copyright holder shall
not be used in advertising or otherwise to promote the sale, use or other
dealings in these Data Files or Software without prior written
authorization of the copyright holder.

SPDX-License-Identifier: Unicode-3.0

## Dictus

`KeyboardHost.m`, `KeyboardHost.swift` and some of the links in `ReturnToApp.swift` are adapted from [Dictus](https://github.com/getdictus/dictus-ios).

MIT License

Copyright (c) 2026 PIVI Solutions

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

## Word lists and swipe typing

`Words.tsv` and `Swipe.tsv` are adapted from the [Dakshina dataset](https://github.com/google-research-datasets/dakshina) (Google, CC BY-SA 4.0) and [wordfreq](https://github.com/rspeer/wordfreq) (CC BY-SA 4.0), and are shared under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/).

The weights in `SwipeDecoder.swift` were fitted to the [FUTO Swipe dataset](https://huggingface.co/datasets/futo-org/swipe.futo.org), and `swipes.json` in the tests is a small part of it. Both are used under its MIT licence. It is not part of the app.

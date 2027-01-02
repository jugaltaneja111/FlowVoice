# The speech engine's native code looks these up by name.
-keep class com.k2fsa.sherpa.onnx.** { *; }
# Called from tiny.c by name.
-keep class com.jugaltaneja.flowvoice.speech.TinyNative { *; }

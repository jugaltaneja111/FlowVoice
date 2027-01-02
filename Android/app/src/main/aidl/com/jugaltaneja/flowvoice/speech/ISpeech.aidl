package com.jugaltaneja.flowvoice.speech;

/** The offline speech models run in a process of their own, so their memory is given back when they are not needed. */
interface ISpeech {
    /** Loads a model ahead of time. */
    oneway void warm(String engine);
    oneway void begin(int id, String engine, String language, in String[] terms);
    oneway void feed(int id, in byte[] pcm);
    /** Waits for `bytes` of sound to arrive, then for the text. Starts with "!" when something went wrong. */
    String finish(int id, int bytes);
    oneway void cancel(int id);
}

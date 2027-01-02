// The bridge between Tiny.kt and TinyASR's C API. Every handle is used from one thread only.
#define _GNU_SOURCE
#include <jni.h>
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "tinyasr.h"
#include "tinylid.h"

// paragraphs.rs, which get-tinyasr.sh builds into the library.
typedef struct Paragraphs Paragraphs;
Paragraphs *flowvoice_paragraphs_new(const uint8_t *model, size_t size);
int64_t flowvoice_paragraphs(const Paragraphs *m, const char *words, const char *language, uint8_t *breaks, size_t room);

#define NAME(f) Java_com_jugaltaneja_flowvoice_speech_TinyNative_##f
#define EXPORT JNIEXPORT __attribute__((visibility("default")))

static void fail(JNIEnv *env, const char *why) {
    jclass type = (*env)->FindClass(env, "java/lang/IllegalStateException");
    if (type) (*env)->ThrowNew(env, type, why);
}

// Java's "modified UTF-8" is not real UTF-8 for every letter, so text crosses as bytes.
static jbyteArray bytes(JNIEnv *env, const char *text) {
    if (!text) return NULL;
    jsize n = (jsize)strlen(text);
    jbyteArray out = (*env)->NewByteArray(env, n);
    if (out) (*env)->SetByteArrayRegion(env, out, 0, n, (const jbyte *)text);
    return out;
}

static char *copy(JNIEnv *env, jbyteArray from, size_t *size) {
    jsize n = (*env)->GetArrayLength(env, from);
    char *out = malloc((size_t)n + 1);
    if (!out) { fail(env, "Out of memory"); return NULL; }
    (*env)->GetByteArrayRegion(env, from, 0, n, (jbyte *)out);
    out[n] = 0;
    if (size) *size = (size_t)n;
    return out;
}

// From tinyasr.h: steps wait for their slowest part, so only the fastest cores are used.
static int fast_cores(void) {
    int speed[CPU_SETSIZE], n = 0, max = 0, big = 0;
    for (; n < CPU_SETSIZE; n++) {
        char path[64];
        snprintf(path, sizeof path, "/sys/devices/system/cpu/cpu%d/cpu_capacity", n);
        FILE *f = fopen(path, "r");
        if (!f) break;
        if (fscanf(f, "%d", &speed[n]) != 1) speed[n] = 0;
        fclose(f);
        if (speed[n] > max) max = speed[n];
    }
    cpu_set_t set;
    CPU_ZERO(&set);
    for (int i = 0; i < n; i++) if (max > 0 && speed[i] * 10 >= max * 9) { CPU_SET(i, &set); big++; }
    if (big > 0 && sched_setaffinity(0, sizeof set, &set) != 0) return 1;
    return big;
}

EXPORT jlong JNICALL NAME(load)(JNIEnv *env, jclass type, jstring asr, jstring vad) {
    (void)type;
    char why[512] = "";
    const char *a = (*env)->GetStringUTFChars(env, asr, NULL), *v = (*env)->GetStringUTFChars(env, vad, NULL);
    tinyasr_models *m = a && v ? tinyasr_load_file(a, v, why, sizeof why) : NULL;
    if (a) (*env)->ReleaseStringUTFChars(env, asr, a);
    if (v) (*env)->ReleaseStringUTFChars(env, vad, v);
    if (!m) { fail(env, why); return 0; }
    int big = fast_cores();
    tinyasr_set_threads(m, big > 0 ? (uint32_t)(big > 4 ? 4 : big) : 2);
    return (jlong)(intptr_t)m;
}
EXPORT void JNICALL NAME(unload)(JNIEnv *env, jclass type, jlong m) { (void)env; (void)type; tinyasr_free((tinyasr_models *)(intptr_t)m); }

EXPORT jlong JNICALL NAME(open)(JNIEnv *env, jclass type, jlong m, jstring language, jbyteArray terms) {
    (void)type;
    char why[512] = "";
    const char *l = (*env)->GetStringUTFChars(env, language, NULL);
    if (!l) return 0;
    tinyasr_file *f = tinyasr_file_new((const tinyasr_models *)(intptr_t)m, l, 0, why, sizeof why);
    (*env)->ReleaseStringUTFChars(env, language, l);
    if (!f) { fail(env, why); return 0; }
    if (terms) {
        char *words = copy(env, terms, NULL);
        if (words) { tinyasr_file_set_context(f, NULL, words, NULL, 0); free(words); }
    }
    return (jlong)(intptr_t)f;
}
EXPORT void JNICALL NAME(push)(JNIEnv *env, jclass type, jlong f, jfloatArray pcm) {
    (void)type;
    jsize n = (*env)->GetArrayLength(env, pcm);
    jfloat *p = (*env)->GetFloatArrayElements(env, pcm, NULL);
    if (!p) return;
    tinyasr_file_push((tinyasr_file *)(intptr_t)f, p, (size_t)n);
    (*env)->ReleaseFloatArrayElements(env, pcm, p, JNI_ABORT);
}
EXPORT void JNICALL NAME(end)(JNIEnv *env, jclass type, jlong f) { (void)env; (void)type; tinyasr_file_finish((tinyasr_file *)(intptr_t)f); }
EXPORT jbyteArray JNICALL NAME(next)(JNIEnv *env, jclass type, jlong f) { (void)type; return bytes(env, tinyasr_file_next((tinyasr_file *)(intptr_t)f)); }
EXPORT void JNICALL NAME(close)(JNIEnv *env, jclass type, jlong f) { (void)env; (void)type; tinyasr_file_free((tinyasr_file *)(intptr_t)f); }

EXPORT jlong JNICALL NAME(loadDetector)(JNIEnv *env, jclass type, jbyteArray model, jbyteArray vad) {
    (void)type;
    size_t n = 0, k = 0;
    char *a = copy(env, model, &n), *b = a ? copy(env, vad, &k) : NULL;
    TinylidModel *m = b ? tinylid_load((const uint8_t *)a, n) : NULL;
    if (m && tinylid_set_vad(m, (const uint8_t *)b, k) != 0) { tinylid_free(m); m = NULL; }
    free(a); free(b);
    if (!m) fail(env, "The language detector could not be read");
    return (jlong)(intptr_t)m;
}
EXPORT void JNICALL NAME(unloadDetector)(JNIEnv *env, jclass type, jlong m) { (void)env; (void)type; tinylid_free((TinylidModel *)(intptr_t)m); }

// The likeliest of `candidates`, then "=" and how sure it is. Null when there is no speech.
EXPORT jbyteArray JNICALL NAME(detect)(JNIEnv *env, jclass type, jlong m, jfloatArray pcm, jstring candidates) {
    (void)type;
    jsize n = (*env)->GetArrayLength(env, pcm);
    jfloat *p = (*env)->GetFloatArrayElements(env, pcm, NULL);
    const char *c = (*env)->GetStringUTFChars(env, candidates, NULL);
    char language[32] = "", out[64];
    float sure = 0;
    int got = p && c ? tinylid_detect((const TinylidModel *)(intptr_t)m, p, (size_t)n, c, language, sizeof language, &sure) : -1;
    if (c) (*env)->ReleaseStringUTFChars(env, candidates, c);
    if (p) (*env)->ReleaseFloatArrayElements(env, pcm, p, JNI_ABORT);
    if (got != 1) return NULL;
    snprintf(out, sizeof out, "%s=%d", language, (int)(sure * 1000));
    return bytes(env, out);
}

EXPORT jlong JNICALL NAME(loadParagraphs)(JNIEnv *env, jclass type, jbyteArray model) {
    (void)type;
    size_t n = 0;
    char *a = copy(env, model, &n);
    if (!a) return 0;
    Paragraphs *m = flowvoice_paragraphs_new((const uint8_t *)a, n);
    free(a);
    if (!m) fail(env, "The paragraph model could not be read");
    return (jlong)(intptr_t)m;
}
// For each word, one per line, whether a new line (1) or paragraph (2) starts before it.
EXPORT jbyteArray JNICALL NAME(paragraphs)(JNIEnv *env, jclass type, jlong m, jbyteArray words, jstring language) {
    (void)type;
    size_t n = 0;
    char *text = copy(env, words, &n);
    uint8_t *breaks = text ? malloc(n + 1) : NULL;
    const char *l = breaks ? (*env)->GetStringUTFChars(env, language, NULL) : NULL;
    jbyteArray out = NULL;
    if (l) {
        int64_t count = flowvoice_paragraphs((const Paragraphs *)(intptr_t)m, text, l, breaks, n + 1);
        (*env)->ReleaseStringUTFChars(env, language, l);
        if (count >= 0 && (out = (*env)->NewByteArray(env, (jsize)count))) (*env)->SetByteArrayRegion(env, out, 0, (jsize)count, (const jbyte *)breaks);
    }
    free(breaks); free(text);
    return out;
}

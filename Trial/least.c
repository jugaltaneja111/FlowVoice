// Trial only: the least memory TinyASR needs for one short recording, as iOS counts it. least <model> <vad> <language> <wav> <beam> <threads>
#include "tinyasr.h"
#include <libproc.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
static void memory(const char *when) {
    struct rusage_info_v4 u;
    proc_pid_rusage(getpid(), RUSAGE_INFO_V4, (rusage_info_t *)&u);
    printf("RESULT least %s: %.1f MB, at most %.1f MB\n", when, u.ri_phys_footprint / 1048576.0, u.ri_lifetime_max_phys_footprint / 1048576.0);
}
int main(int c, char **v) {
    char why[512];
    memory("before");
    tinyasr_models *m = tinyasr_load_file(v[1], v[2], why, sizeof why);
    if (!m) { puts(why); return 1; }
    tinyasr_set_threads(m, atoi(v[6]));
    memory("loaded");
    FILE *f = fopen(v[4], "rb");
    fseek(f, 44, 0);
    tinyasr_file *t = tinyasr_file_new(m, v[3], atoi(v[5]), why, sizeof why);
    short s[1600];
    float p[1600];
    const char *w;
    for (size_t n; (n = fread(s, 2, 1600, f)) > 0;) {
        for (size_t i = 0; i < n; i++) p[i] = s[i] / 32768.f;
        tinyasr_file_push(t, p, n);
        while ((w = tinyasr_file_next(t))) printf("%.60s\n", w);
    }
    tinyasr_file_finish(t);
    while ((w = tinyasr_file_next(t))) printf("%.60s\n", w);
    memory("read one recording");
}

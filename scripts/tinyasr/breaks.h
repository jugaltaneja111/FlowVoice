/* Added to TinyASR by FlowVoice: paragraphs for a finished text. See breaks.rs. */
#ifndef FLOWVOICE_BREAKS_H
#define FLOWVOICE_BREAKS_H
#ifdef __cplusplus
extern "C" {
#endif
/* The text with line breaks where a paragraph ends, or NULL when nothing changes. Free it with flowvoice_breaks_free. */
char *flowvoice_breaks(const char *text, const char *lang);
void flowvoice_breaks_free(char *p);
#ifdef __cplusplus
}
#endif
#endif

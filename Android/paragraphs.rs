
// Added by FlowVoice (Android/paragraphs.rs). Recognition writes a dictation phrase by phrase, so paragraphs are found
// afterwards, in the whole text, and for text from other engines too.

/// Loads a `.tpar` model on its own. Null when the bytes are not one.
/// # Safety: p is null or points to n bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn flowvoice_paragraphs_new(p: *const u8, n: usize) -> *mut crate::tinypar::TinyPar {
    match unsafe { bytes(p, n) }.map(crate::tinypar::TinyPar::from_bytes) {
        Some(Ok(m)) => Box::into_raw(Box::new(m)),
        _ => core::ptr::null_mut(),
    }
}

/// Where the lines and paragraphs of a text start. `words` holds one word per line, and a word that follows the one
/// before it without a space starts with a tab. Sets out[i] to 1 (new line) or 2 (new paragraph) before word i, else to
/// 0, and returns how many words there are, or -1 when `out` has no room for them.
/// # Safety: m comes from flowvoice_paragraphs_new, the strings end with NUL, and out has room for n bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn flowvoice_paragraphs(m: *const crate::tinypar::TinyPar, words: *const c_char, lang: *const c_char, out: *mut u8, n: usize) -> i64 {
    let (Some(m), words, lang) = (unsafe { m.as_ref() }, unsafe { text(words) }, unsafe { text(lang) }) else { return -1 };
    let list: Vec<Word> = words
        .split('\n')
        .filter(|w| !w.is_empty())
        .map(|w| {
            let t = w.strip_prefix('\t');
            Word { text: String::from(t.unwrap_or(w)), start: 0.0, end: 0.0, join: t.is_some() }
        })
        .collect();
    if out.is_null() || list.len() > n {
        return -1;
    }
    let count = list.len();
    let breaks = unsafe { core::slice::from_raw_parts_mut(out, count) };
    breaks.fill(0);
    let mut i = 0;
    for w in crate::tinypar::ParaState::new().format_piece(m, list, &[], lang) {
        let kind = match w.text.as_str() { "\n" => 1, "\n\n" => 2, _ => 0 };
        if kind == 0 { i += 1 } else if i < count { breaks[i] = kind }
    }
    count as i64
}

/// # Safety: m comes from flowvoice_paragraphs_new and is not used again.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn flowvoice_paragraphs_free(m: *mut crate::tinypar::TinyPar) {
    if !m.is_null() { drop(unsafe { Box::from_raw(m) }) }
}

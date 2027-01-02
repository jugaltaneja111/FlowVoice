//! Added to TinyASR by FlowVoice (scripts/get-tinyasr.sh). TinyASR breaks a text into paragraphs only while it
//! recognises it. FlowVoice reads a recording phrase by phrase and then tidies the words, so it asks for the breaks
//! once the text is finished, whichever engine heard it. The model is TinyASR's tinypar.tpar, kept in the library.
#![allow(unsafe_code)]

use std::ffi::{c_char, CStr, CString};
use std::sync::OnceLock;

use crate::{tinypar::TinyPar, Word};

static MODEL: OnceLock<Option<TinyPar>> = OnceLock::new();

/// The text with "\n" or "\n\n" where a paragraph ends, or NULL when nothing changes. Free it with
/// flowvoice_breaks_free.
/// # Safety: text and lang are NUL-terminated.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn flowvoice_breaks(text: *const c_char, lang: *const c_char) -> *mut c_char {
    if text.is_null() || lang.is_null() {
        return std::ptr::null_mut();
    }
    let (Ok(text), Ok(lang)) = (unsafe { CStr::from_ptr(text) }.to_str(), unsafe { CStr::from_ptr(lang) }.to_str()) else {
        return std::ptr::null_mut();
    };
    let Some(model) = MODEL.get_or_init(|| TinyPar::from_bytes(include_bytes!("tinypar.tpar")).ok()) else {
        return std::ptr::null_mut();
    };
    let mut words = Vec::new();
    for w in text.split_whitespace() {
        // Chinese and Japanese have no spaces after a sentence, so it is cut there and joined again.
        for (i, part) in w.split_inclusive(['。', '？', '！']).enumerate() {
            words.push(Word { text: part.into(), start: 0.0, end: 0.0, join: i > 0 });
        }
    }
    let mut out = String::new();
    let mut broken = false;
    for w in model.format_all(vec![words], lang) {
        broken |= w.text.starts_with('\n');
        if !out.is_empty() && !w.join {
            out.push(' ');
        }
        out.push_str(&w.text);
    }
    if broken { CString::new(out).map_or(std::ptr::null_mut(), CString::into_raw) } else { std::ptr::null_mut() }
}

/// # Safety: p is NULL or came from flowvoice_breaks.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn flowvoice_breaks_free(p: *mut c_char) {
    if !p.is_null() {
        drop(unsafe { CString::from_raw(p) });
    }
}

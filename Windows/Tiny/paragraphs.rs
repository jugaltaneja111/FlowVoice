//! FlowVoice's addition to TinyASR: paragraphs for a text that is already written, whichever engine wrote it.
//! GetTinyAsr.ps1 copies this file into TinyASR's src folder before it builds the library.
#![allow(unsafe_code)]

use alloc::boxed::Box;
use alloc::string::String;
use alloc::vec::Vec;
use core::ffi::{c_char, CStr};

use crate::tinypar::TinyPar;
use crate::Word;

/// The words of `text`, also cut after the full stops of languages written without spaces.
fn words(text: &str) -> Vec<Word> {
    let mut all = Vec::new();
    let mut add = |part: &str, join: bool| all.push(Word { text: String::from(part), start: 0.0, end: 0.0, join });
    for word in text.split_whitespace() {
        let mut from = 0;
        for (at, c) in word.char_indices() {
            let end = at + c.len_utf8();
            if matches!(c, '。' | '！' | '？') && end < word.len() && !word[end..].starts_with(['。', '！', '？', '」', '』', '”', '）']) {
                add(&word[from..end], from > 0);
                from = end;
            }
        }
        add(&word[from..], from > 0);
    }
    all
}

/// Loads tinypar.tpar. Null when it is not one.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn flowvoice_paragraphs_load(data: *const u8, len: usize) -> *mut TinyPar {
    if data.is_null() {
        return core::ptr::null_mut();
    }
    // SAFETY: the caller passes len bytes at data.
    let data = unsafe { core::slice::from_raw_parts(data, len) };
    TinyPar::from_bytes(data).map_or(core::ptr::null_mut(), |m| Box::into_raw(Box::new(m)))
}

/// Writes `text` with line breaks between its paragraphs to `out` and returns its length in bytes, without the 0 after
/// it. -1 when something is missing or `out` is too small. Each break takes the place of a space or adds two bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn flowvoice_paragraphs(m: *const TinyPar, text: *const c_char, lang: *const c_char, out: *mut u8, size: usize) -> i32 {
    if m.is_null() || text.is_null() || lang.is_null() || out.is_null() {
        return -1;
    }
    // SAFETY: m came from flowvoice_paragraphs_load, and text and lang end with a 0.
    let (m, text, lang) = unsafe { (&*m, CStr::from_ptr(text), CStr::from_ptr(lang)) };
    let (Ok(text), Ok(lang)) = (text.to_str(), lang.to_str()) else { return -1 };
    let mut result = String::with_capacity(text.len() + 64);
    for word in m.format_all(alloc::vec![words(text)], lang) {
        if !result.is_empty() && !word.join {
            result.push(' ');
        }
        result.push_str(&word.text);
    }
    if result.len() >= size {
        return -1;
    }
    // SAFETY: out has size bytes, which is more than the text and its 0.
    unsafe {
        core::ptr::copy_nonoverlapping(result.as_ptr(), out, result.len());
        *out.add(result.len()) = 0;
    }
    result.len() as i32
}

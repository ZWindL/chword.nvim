pub mod segmenter;

use std::slice;

use segmenter::{
    segment_text, AsciiBitmap, ChwordToken, SegmentOptions, OPT_MERGE_PUNCTUATION,
    OPT_RESPECT_ISKEYWORD,
};

/// Current C ABI version for compatibility checks from LuaJIT FFI.
pub const CHWORD_ABI_VERSION: u32 = 1;

/// Return codes for `chword_segment_utf8`.
pub const ERR_INVALID_UTF8: i32 = -1;
pub const ERR_INVALID_ARGS: i32 = -2;

#[no_mangle]
pub extern "C" fn chword_abi_version() -> u32 {
    CHWORD_ABI_VERSION
}

/// Segments a UTF-8 byte buffer into `ChwordToken`s.
///
/// # Safety
/// - If `len > 0`, `ptr` must point to a valid readable buffer of at least `len` bytes.
/// - If `out_cap > 0`, `out_buf` must point to a valid writable buffer of at least `out_cap` `ChwordToken`s.
///
/// # Returns
/// - `>= 0`: total number of tokens produced.
///   - If return value `<= out_cap`, all tokens are written to `out_buf`.
///   - If return value `> out_cap`, caller should grow `out_buf` and retry.
/// - `-1` (`ERR_INVALID_UTF8`): input bytes are not valid UTF-8 (never panics).
/// - `-2` (`ERR_INVALID_ARGS`): null pointer passed with non-zero length/capacity.
#[no_mangle]
pub unsafe extern "C" fn chword_segment_utf8(
    ptr: *const u8,
    len: usize,
    options_flags: u32,
    iskeyword_lo: u64,
    iskeyword_hi: u64,
    out_buf: *mut ChwordToken,
    out_cap: usize,
) -> i32 {
    if len == 0 {
        return 0;
    }
    if ptr.is_null() || (out_cap > 0 && out_buf.is_null()) {
        return ERR_INVALID_ARGS;
    }

    let bytes = slice::from_raw_parts(ptr, len);
    let Ok(text) = std::str::from_utf8(bytes) else {
        return ERR_INVALID_UTF8;
    };

    let opts = SegmentOptions {
        merge_punctuation: (options_flags & OPT_MERGE_PUNCTUATION) != 0,
        respect_iskeyword: (options_flags & OPT_RESPECT_ISKEYWORD) != 0,
        iskeyword: AsciiBitmap::from_raw(iskeyword_lo, iskeyword_hi),
    };

    let tokens = segment_text(text, opts);
    let count = tokens.len();

    if count <= out_cap && count > 0 {
        std::ptr::copy_nonoverlapping(tokens.as_ptr(), out_buf, count);
    }

    count as i32
}

#[cfg(test)]
mod ffi_tests {
    use super::*;
    use crate::segmenter::TokenKind;

    #[test]
    fn test_ffi_valid_utf8_and_retry_buffer() {
        let text = "中文分词测试";
        let (lo, hi) = AsciiBitmap::default_vim().to_raw();
        let flags = OPT_MERGE_PUNCTUATION | OPT_RESPECT_ISKEYWORD;

        let mut small = [ChwordToken::ZEROED; 1];
        let needed = unsafe {
            chword_segment_utf8(
                text.as_ptr(),
                text.len(),
                flags,
                lo,
                hi,
                small.as_mut_ptr(),
                small.len(),
            )
        };
        assert!(needed >= 2);

        let mut buf = vec![ChwordToken::ZEROED; needed as usize];
        let written = unsafe {
            chword_segment_utf8(
                text.as_ptr(),
                text.len(),
                flags,
                lo,
                hi,
                buf.as_mut_ptr(),
                buf.len(),
            )
        };
        assert_eq!(written, needed);
        assert_eq!(buf[0].kind, TokenKind::Word as u8);
        assert_eq!(buf[0].start, 0);
    }

    #[test]
    fn test_ffi_invalid_utf8_returns_error_without_panic() {
        let invalid: [u8; 4] = [0xFF, 0xFE, 0x80, 0x81];
        let mut buf = [ChwordToken::ZEROED; 8];
        let rc = unsafe {
            chword_segment_utf8(
                invalid.as_ptr(),
                invalid.len(),
                OPT_MERGE_PUNCTUATION,
                0,
                0,
                buf.as_mut_ptr(),
                buf.len(),
            )
        };
        assert_eq!(rc, ERR_INVALID_UTF8);
    }
}

use std::sync::OnceLock;

use icu_segmenter::options::WordBreakInvariantOptions;
use icu_segmenter::{WordSegmenter, WordSegmenterBorrowed};

/// Token classification matching the C ABI wire representation.
#[repr(u8)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TokenKind {
    Whitespace = 0,
    Word = 1,
    AsciiWord = 2,
    Punctuation = 3,
}

/// Token flag bits.
pub const FLAG_HAS_NON_ASCII: u8 = 0x01;

/// Option flag bits for the C ABI.
pub const OPT_MERGE_PUNCTUATION: u32 = 0x01;
pub const OPT_RESPECT_ISKEYWORD: u32 = 0x02;

/// 128-bit bitmap representing ASCII `'iskeyword'` membership (`0..128`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct AsciiBitmap {
    lo: u64,
    hi: u64,
}

impl AsciiBitmap {
    #[inline]
    pub const fn from_raw(lo: u64, hi: u64) -> Self {
        Self { lo, hi }
    }

    /// Default Vim `'iskeyword'` for ASCII: `[A-Za-z0-9_]`.
    pub fn default_vim() -> Self {
        let mut bitmap = Self::default();
        for b in 0u8..128 {
            if b.is_ascii_alphanumeric() || b == b'_' {
                bitmap.insert(b);
            }
        }
        bitmap
    }

    #[inline]
    pub const fn is_empty(self) -> bool {
        (self.lo | self.hi) == 0
    }

    #[inline]
    pub fn insert(&mut self, byte: u8) {
        if byte < 64 {
            self.lo |= 1u64 << byte;
        } else if byte < 128 {
            self.hi |= 1u64 << (byte - 64);
        }
    }

    #[inline]
    pub const fn contains(self, byte: u8) -> bool {
        if byte < 64 {
            (self.lo & (1u64 << byte)) != 0
        } else if byte < 128 {
            (self.hi & (1u64 << (byte - 64))) != 0
        } else {
            false
        }
    }

    #[inline]
    pub const fn to_raw(self) -> (u64, u64) {
        (self.lo, self.hi)
    }
}

#[repr(C)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ChwordToken {
    /// UTF-8 byte offset (inclusive).
    pub start: u32,
    /// UTF-8 byte offset (exclusive).
    pub end: u32,
    /// UTF-8 byte offset of the last base character in this token.
    pub last_char_start: u32,
    /// `TokenKind as u8`: 0=Whitespace, 1=Word, 2=AsciiWord, 3=Punctuation.
    pub kind: u8,
    /// Bit 0: contains non-ASCII byte(s).
    pub flags: u8,
    pub _pad: u16,
}

impl ChwordToken {
    pub const ZEROED: Self = Self {
        start: 0,
        end: 0,
        last_char_start: 0,
        kind: 0,
        flags: 0,
        _pad: 0,
    };
}

#[derive(Debug, Clone, Copy)]
pub struct SegmentOptions {
    pub merge_punctuation: bool,
    pub respect_iskeyword: bool,
    pub iskeyword: AsciiBitmap,
}

impl Default for SegmentOptions {
    fn default() -> Self {
        Self {
            merge_punctuation: true,
            respect_iskeyword: true,
            iskeyword: AsciiBitmap::default_vim(),
        }
    }
}

#[derive(Debug, Clone, Copy)]
struct RawToken {
    start: usize,
    end: usize,
    kind: TokenKind,
}

static WORD_SEGMENTER: OnceLock<WordSegmenterBorrowed<'static>> = OnceLock::new();

#[inline]
fn get_segmenter() -> WordSegmenterBorrowed<'static> {
    *WORD_SEGMENTER
        .get_or_init(|| WordSegmenter::new_auto(WordBreakInvariantOptions::default()))
}

/// Returns true if `c` is a trailing combining mark or variation selector that
/// attaches visually to the preceding base character in terminal / Neovim cells.
#[inline]
fn is_combining_or_vs(c: char) -> bool {
    matches!(
        c as u32,
        0x0300..=0x036F       // Combining Diacritical Marks
            | 0x1AB0..=0x1AFF // Combining Diacritical Marks Extended
            | 0x1DC0..=0x1DFF // Combining Diacritical Marks Supplement
            | 0x20D0..=0x20FF // Combining Diacritical Marks for Symbols
            | 0xFE00..=0xFE0F // Variation Selectors
            | 0xFE20..=0xFE2F // Combining Half Marks
            | 0xE0100..=0xE01EF // Variation Selectors Supplement
    )
}

/// Returns true for CJK, Kana, Hangul, Southeast Asian scripts, and CJK punctuation
/// that should never merge with adjacent ASCII identifiers.
#[inline]
fn is_non_joining_script(c: char) -> bool {
    matches!(
        c as u32,
        0x0E00..=0x0E7F       // Thai
            | 0x0E80..=0x0EFF // Lao
            | 0x0F00..=0x0FFF // Tibetan
            | 0x1000..=0x109F // Myanmar
            | 0x1100..=0x11FF // Hangul Jamo
            | 0x1780..=0x17FF // Khmer
            | 0x2E80..=0x2EFF // CJK Radicals Supplement
            | 0x2F00..=0x2FDF // Kangxi Radicals
            | 0x3000..=0x303F // CJK Symbols and Punctuation
            | 0x3040..=0x309F // Hiragana
            | 0x30A0..=0x30FF // Katakana
            | 0x3100..=0x312F // Bopomofo
            | 0x3130..=0x318F // Hangul Compatibility Jamo
            | 0x31F0..=0x31FF // Katakana Phonetic Extensions
            | 0x3200..=0x32FF // Enclosed CJK Letters and Months
            | 0x3300..=0x33FF // CJK Compatibility
            | 0x3400..=0x4DBF // CJK Unified Ideographs Extension A
            | 0x4E00..=0x9FFF // CJK Unified Ideographs
            | 0xA960..=0xA97F // Hangul Jamo Extended-A
            | 0xAC00..=0xD7AF // Hangul Syllables
            | 0xD7B0..=0xD7FF // Hangul Jamo Extended-B
            | 0xF900..=0xFAFF // CJK Compatibility Ideographs
            | 0xFE30..=0xFE4F // CJK Compatibility Forms
            | 0xFF00..=0xFFEF // Halfwidth and Fullwidth Forms
            | 0x20000..=0x2FA1F // CJK Unified Ideographs Extensions B-F & Compatibility Supplement
            | 0x30000..=0x323AF // CJK Unified Ideographs Extensions G-H
    )
}

/// Returns true if a non-ASCII char should join with adjacent ASCII keyword bytes
/// inside an ICU run (e.g. accented Latin `café`, combining marks `e\u{0301}`).
#[inline]
fn joins_with_ascii_keyword(c: char) -> bool {
    if c.is_whitespace() {
        return false;
    }
    if is_combining_or_vs(c) || c == '\u{200D}' {
        return true;
    }
    !is_non_joining_script(c) && c.is_alphanumeric()
}

/// Byte offset (relative to `slice`) of the last base character in `slice`.
fn compute_last_char_start(slice: &str) -> usize {
    let mut last_idx = 0usize;
    for (idx, c) in slice.char_indices().rev() {
        last_idx = idx;
        if !is_combining_or_vs(c) {
            return idx;
        }
    }
    last_idx
}

fn push_icu_tokens(text: &str, base_offset: usize, out: &mut Vec<RawToken>) {
    if text.is_empty() {
        return;
    }
    let mut iter = get_segmenter().segment_str(text).iter_with_word_type();
    let Some((mut prev_idx, _)) = iter.next() else {
        return;
    };

    for (idx, word_type) in iter {
        if idx > prev_idx {
            let slice = &text[prev_idx..idx];
            let kind = if slice.chars().all(char::is_whitespace) {
                TokenKind::Whitespace
            } else if word_type.is_word_like() {
                if slice.is_ascii() {
                    TokenKind::AsciiWord
                } else {
                    TokenKind::Word
                }
            } else {
                TokenKind::Punctuation
            };
            out.push(RawToken {
                start: base_offset + prev_idx,
                end: base_offset + idx,
                kind,
            });
        }
        prev_idx = idx;
    }
}

fn push_ascii_iskeyword_tokens(
    text: &str,
    base_offset: usize,
    iskeyword: AsciiBitmap,
    out: &mut Vec<RawToken>,
) {
    let bytes = text.as_bytes();
    let len = bytes.len();
    let mut i = 0usize;

    while i < len {
        let start = i;
        let b = bytes[i];
        let kind = if b.is_ascii_whitespace() {
            while i < len && bytes[i].is_ascii_whitespace() {
                i += 1;
            }
            TokenKind::Whitespace
        } else if iskeyword.contains(b) {
            while i < len && iskeyword.contains(bytes[i]) {
                i += 1;
            }
            TokenKind::AsciiWord
        } else {
            i += 1;
            TokenKind::Punctuation
        };
        out.push(RawToken {
            start: base_offset + start,
            end: base_offset + i,
            kind,
        });
    }
}

/// Builds a per-byte mask indicating which bytes belong to an ICU run (`true`) vs
/// a pure-ASCII Vim `iskeyword` run (`false`).
fn build_icu_run_mask(text: &str, iskeyword: AsciiBitmap) -> Vec<bool> {
    let bytes = text.as_bytes();
    let len = bytes.len();
    let mut is_icu = vec![false; len];

    for (idx, c) in text.char_indices() {
        if c.is_ascii() {
            continue;
        }
        let c_end = idx + c.len_utf8();
        is_icu[idx..c_end].fill(true);

        if joins_with_ascii_keyword(c) {
            let mut left = idx;
            while left > 0 && bytes[left - 1] < 0x80 && iskeyword.contains(bytes[left - 1]) {
                left -= 1;
                is_icu[left] = true;
            }
            let mut right = c_end;
            while right < len && bytes[right] < 0x80 && iskeyword.contains(bytes[right]) {
                is_icu[right] = true;
                right += 1;
            }
        }
    }

    is_icu
}

fn collect_raw_tokens(text: &str, opts: SegmentOptions) -> Vec<RawToken> {
    let mut raw = Vec::with_capacity((text.len() / 2).max(8));
    let use_iskeyword = opts.respect_iskeyword && !opts.iskeyword.is_empty();

    if !use_iskeyword {
        push_icu_tokens(text, 0, &mut raw);
        return raw;
    }

    if text.is_ascii() {
        push_ascii_iskeyword_tokens(text, 0, opts.iskeyword, &mut raw);
        return raw;
    }

    let is_icu = build_icu_run_mask(text, opts.iskeyword);
    let len = text.len();
    let mut i = 0usize;
    while i < len {
        let run_icu = is_icu[i];
        let start = i;
        while i < len && is_icu[i] == run_icu {
            i += 1;
        }
        let slice = &text[start..i];
        if run_icu {
            push_icu_tokens(slice, start, &mut raw);
        } else {
            push_ascii_iskeyword_tokens(slice, start, opts.iskeyword, &mut raw);
        }
    }

    raw
}

fn normalize_tokens(raw: Vec<RawToken>, merge_punctuation: bool) -> Vec<RawToken> {
    let mut normalized: Vec<RawToken> = Vec::with_capacity(raw.len());
    for tok in raw {
        if let Some(prev) = normalized.last_mut() {
            let same_mergeable_kind = (prev.kind == TokenKind::Whitespace
                && tok.kind == TokenKind::Whitespace)
                || (merge_punctuation
                    && prev.kind == TokenKind::Punctuation
                    && tok.kind == TokenKind::Punctuation);
            if same_mergeable_kind && prev.end == tok.start {
                prev.end = tok.end;
                continue;
            }
        }
        normalized.push(tok);
    }
    normalized
}

fn finalize_tokens(text: &str, normalized: Vec<RawToken>) -> Vec<ChwordToken> {
    normalized
        .into_iter()
        .map(|tok| {
            let slice = &text[tok.start..tok.end];
            let last_char_start = tok.start + compute_last_char_start(slice);
            let flags = if slice.is_ascii() {
                0
            } else {
                FLAG_HAS_NON_ASCII
            };
            ChwordToken {
                start: tok.start as u32,
                end: tok.end as u32,
                last_char_start: last_char_start as u32,
                kind: tok.kind as u8,
                flags,
                _pad: 0,
            }
        })
        .collect()
}

/// Segments `text` into normalized `ChwordToken`s.
pub fn segment_text(text: &str, opts: SegmentOptions) -> Vec<ChwordToken> {
    if text.is_empty() {
        return Vec::new();
    }
    let raw = collect_raw_tokens(text, opts);
    let normalized = normalize_tokens(raw, opts.merge_punctuation);
    finalize_tokens(text, normalized)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn token_texts<'a>(text: &'a str, tokens: &[ChwordToken]) -> Vec<(&'a str, u8)> {
        tokens
            .iter()
            .map(|t| (&text[t.start as usize..t.end as usize], t.kind))
            .collect()
    }

    #[test]
    fn test_chinese_sentence_merge_punct() {
        let text = "我今天学习了人工智能和自然语言处理，非常有趣！";
        let tokens = segment_text(text, SegmentOptions::default());
        let words: Vec<&str> = tokens
            .iter()
            .filter(|t| t.kind != TokenKind::Whitespace as u8)
            .map(|t| &text[t.start as usize..t.end as usize])
            .collect();
        assert_eq!(
            words,
            vec![
                "我", "今天", "学习", "了", "人工", "智能", "和", "自然", "语言", "处理", "，",
                "非常", "有趣", "！"
            ]
        );
        for t in &tokens {
            assert!(text.is_char_boundary(t.start as usize));
            assert!(text.is_char_boundary(t.end as usize));
            assert!(text.is_char_boundary(t.last_char_start as usize));
            assert!(t.last_char_start >= t.start && t.last_char_start < t.end);
        }
    }

    #[test]
    fn test_pure_ascii_respect_iskeyword_vs_icu() {
        let text = "don't foo_bar 3.14";
        let with_isk = segment_text(text, SegmentOptions::default());
        assert_eq!(
            token_texts(text, &with_isk),
            vec![
                ("don", TokenKind::AsciiWord as u8),
                ("'", TokenKind::Punctuation as u8),
                ("t", TokenKind::AsciiWord as u8),
                (" ", TokenKind::Whitespace as u8),
                ("foo_bar", TokenKind::AsciiWord as u8),
                (" ", TokenKind::Whitespace as u8),
                ("3", TokenKind::AsciiWord as u8),
                (".", TokenKind::Punctuation as u8),
                ("14", TokenKind::AsciiWord as u8),
            ]
        );

        let without_isk = segment_text(
            text,
            SegmentOptions {
                respect_iskeyword: false,
                ..Default::default()
            },
        );
        assert_eq!(
            token_texts(text, &without_isk),
            vec![
                ("don't", TokenKind::AsciiWord as u8),
                (" ", TokenKind::Whitespace as u8),
                ("foo_bar", TokenKind::AsciiWord as u8),
                (" ", TokenKind::Whitespace as u8),
                ("3.14", TokenKind::AsciiWord as u8),
            ]
        );
    }

    #[test]
    fn test_variation_selector_last_char_start() {
        let text = "测试❤️完成";
        let tokens = segment_text(text, SegmentOptions::default());
        let heart = tokens
            .iter()
            .find(|t| &text[t.start as usize..t.end as usize] == "❤️")
            .expect("heart token");
        assert_eq!(heart.last_char_start, heart.start);
    }

    #[test]
    fn test_consecutive_punctuation_option() {
        let text = "（“你好”，世界！）";
        let merged = segment_text(
            text,
            SegmentOptions {
                merge_punctuation: true,
                ..Default::default()
            },
        );
        let unmerged = segment_text(
            text,
            SegmentOptions {
                merge_punctuation: false,
                ..Default::default()
            },
        );
        assert_eq!(
            token_texts(text, &merged),
            vec![
                ("（“", TokenKind::Punctuation as u8),
                ("你好", TokenKind::Word as u8),
                ("”，", TokenKind::Punctuation as u8),
                ("世界", TokenKind::Word as u8),
                ("！）", TokenKind::Punctuation as u8),
            ]
        );
        assert_eq!(
            token_texts(text, &unmerged),
            vec![
                ("（", TokenKind::Punctuation as u8),
                ("“", TokenKind::Punctuation as u8),
                ("你好", TokenKind::Word as u8),
                ("”", TokenKind::Punctuation as u8),
                ("，", TokenKind::Punctuation as u8),
                ("世界", TokenKind::Word as u8),
                ("！", TokenKind::Punctuation as u8),
                ("）", TokenKind::Punctuation as u8),
            ]
        );
    }

    #[test]
    fn test_mixed_code_and_chinese_comment() {
        let text = r#"local user_name = "你好世界" -- 获取用户名称"#;
        let tokens = segment_text(text, SegmentOptions::default());
        let non_ws: Vec<(&str, u8)> = token_texts(text, &tokens)
            .into_iter()
            .filter(|(_, k)| *k != TokenKind::Whitespace as u8)
            .collect();
        assert_eq!(non_ws[0], ("local", TokenKind::AsciiWord as u8));
        assert_eq!(non_ws[1], ("user_name", TokenKind::AsciiWord as u8));
        assert_eq!(non_ws[2], ("=", TokenKind::Punctuation as u8));
        assert_eq!(non_ws[3], ("\"", TokenKind::Punctuation as u8));
        assert_eq!(non_ws[4], ("你好", TokenKind::Word as u8));
        assert_eq!(non_ws[5], ("世界", TokenKind::Word as u8));
        assert_eq!(non_ws[6], ("\"", TokenKind::Punctuation as u8));
        assert_eq!(non_ws[7], ("--", TokenKind::Punctuation as u8));
    }

    #[test]
    fn test_custom_iskeyword_hyphen() {
        let mut isk = AsciiBitmap::default_vim();
        isk.insert(b'-');
        let text = "background-color: 中文测试;";
        let tokens = segment_text(
            text,
            SegmentOptions {
                merge_punctuation: true,
                respect_iskeyword: true,
                iskeyword: isk,
            },
        );
        let non_ws: Vec<(&str, u8)> = token_texts(text, &tokens)
            .into_iter()
            .filter(|(_, k)| *k != TokenKind::Whitespace as u8)
            .collect();
        assert_eq!(non_ws[0], ("background-color", TokenKind::AsciiWord as u8));
        assert_eq!(non_ws[1], (":", TokenKind::Punctuation as u8));
    }

    #[test]
    fn test_accented_latin_and_combining_marks() {
        let text = "去café喝咖啡 e\u{0301}测试";
        let tokens = segment_text(text, SegmentOptions::default());
        let words: Vec<&str> = tokens
            .iter()
            .filter(|t| t.kind != TokenKind::Whitespace as u8)
            .map(|t| &text[t.start as usize..t.end as usize])
            .collect();
        assert!(words.contains(&"café"));
        assert!(words.contains(&"e\u{0301}"));
        let e_tok = tokens
            .iter()
            .find(|t| &text[t.start as usize..t.end as usize] == "e\u{0301}")
            .unwrap();
        assert_eq!(e_tok.last_char_start, e_tok.start);
    }

    #[test]
    fn test_japanese_and_emoji_and_numbers() {
        let text = "日本語のテスト😀v2.0.1";
        let tokens = segment_text(text, SegmentOptions::default());
        let non_ws: Vec<(&str, u8)> = token_texts(text, &tokens)
            .into_iter()
            .filter(|(_, k)| *k != TokenKind::Whitespace as u8)
            .collect();
        assert!(non_ws.iter().any(|(s, _)| *s == "😀"));
        assert!(non_ws
            .iter()
            .any(|(s, k)| *s == "v2" && *k == TokenKind::AsciiWord as u8));
    }

    #[test]
    fn test_empty_and_whitespace() {
        assert!(segment_text("", SegmentOptions::default()).is_empty());
        let ws = "   \t　 ";
        let tokens = segment_text(ws, SegmentOptions::default());
        assert_eq!(tokens.len(), 1);
        assert_eq!(tokens[0].kind, TokenKind::Whitespace as u8);
        assert_eq!(tokens[0].start, 0);
        assert_eq!(tokens[0].end, ws.len() as u32);
    }
}

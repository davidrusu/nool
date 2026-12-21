//! Full-size pictures, kept in logos storage.
//!
//! A document's artifacts travel as single network messages, so a picture past ~120 KiB cannot
//! be one. What gets embedded instead is a small JPEG *preview*, an ordinary picture artifact to
//! the hub and to every peer (older Nools included), with a JPEG comment segment saying where
//! the original is: its storage id and the key that opens it.
//!
//! Logos storage is a public network: anyone who learns an id can fetch what it names. So the
//! original is stored encrypted, under a fresh key that lives only in the document.
//!
//! Embeds come from peers: the reference, the fetched bytes and the picture inside them are all
//! checked before use, and decoding is bounded.

use std::ffi::{CStr, c_char, c_int};
use std::io::Cursor;
use std::path::Path;

use chacha20poly1305::aead::{Aead, KeyInit};
use chacha20poly1305::{ChaCha20Poly1305, Key, Nonce};
use image::codecs::jpeg::JpegEncoder;
use image::codecs::png::PngEncoder;
use image::imageops::FilterType;
use image::{DynamicImage, ImageDecoder, ImageEncoder, ImageReader, Limits, Rgb, RgbImage};
use serde_json::{Value as Json, json};

use crate::ffi::{path, write_err};

/// The largest original taken, and so the largest a reference may claim.
const MAX_ORIGINAL: u64 = 100 * 1024 * 1024;
/// The cipher's authentication tag.
const TAG: u64 = 16;
/// A preview's bytes, reference included: under the hub's 120 KiB frame with room to spare.
const PREVIEW_BYTES: usize = 96 * 1024;
const PREVIEW_EDGE: u32 = 1400;
/// The rendering a document shows. Basecamp takes pictures up to 4096 px and 6 MB, and 64 MB of
/// them per app: one within these limits is shown as it is, a bigger one made to fit.
const SCREEN_EDGE: u32 = 4096;
const SCREEN_BYTES: usize = 3 * 1024 * 1024;
const SCREEN_PIXELS: u64 = 8_400_000;
/// What a bigger one is made to fit: sharp at full column width on a 2x display.
const FITTED_PIXELS: f64 = 5_000_000.0;
const MAX_DECODE_EDGE: u32 = 30_000;
const MAX_DECODE_BYTES: u64 = 768 * 1024 * 1024;

/// Opens the comment segment that carries a reference; JSON follows.
const MAGIC: &[u8] = b"nool/original/1\n";

/// Where a picture's original is, as its preview carries it.
#[derive(Clone, Debug, PartialEq)]
struct Reference {
    cid: String,
    key: [u8; 32],
    /// The original's size in bytes, before encryption.
    size: u64,
}

pub struct NoolOriginal {
    preview: Vec<u8>,
    key: [u8; 32],
    size: u64,
}

type Res<T> = Result<T, String>;

/// Encrypts with a key used for nothing else, which is why the nonce can be fixed.
fn seal(key: &[u8; 32], bytes: &[u8]) -> Res<Vec<u8>> {
    ChaCha20Poly1305::new(Key::from_slice(key))
        .encrypt(&Nonce::default(), bytes)
        .map_err(|_| "could not encrypt the picture".into())
}

fn unseal(key: &[u8; 32], bytes: &[u8]) -> Res<Vec<u8>> {
    ChaCha20Poly1305::new(Key::from_slice(key))
        .decrypt(&Nonce::default(), bytes)
        .map_err(|_| "the stored picture does not match its preview".into())
}

struct Picture {
    image: DynamicImage,
    icc: Option<Vec<u8>>,
    /// Stored the right way up, so whatever draws the bytes need not turn them.
    upright: bool,
}

/// Decodes a PNG or JPEG the right way up.
fn decode(bytes: &[u8]) -> Res<Picture> {
    let bad = |e: image::ImageError| format!("not a picture Nool can read ({e})");
    let mut reader = ImageReader::new(Cursor::new(bytes))
        .with_guessed_format()
        .map_err(|e| e.to_string())?;
    let mut limits = Limits::default();
    limits.max_image_width = Some(MAX_DECODE_EDGE);
    limits.max_image_height = Some(MAX_DECODE_EDGE);
    limits.max_alloc = Some(MAX_DECODE_BYTES);
    reader.limits(limits);
    let mut decoder = reader.into_decoder().map_err(bad)?;
    if decoder.total_bytes() > MAX_DECODE_BYTES {
        return Err("the picture has too many pixels".into());
    }
    let orientation = decoder.orientation().map_err(bad)?;
    let icc = decoder.icc_profile().ok().flatten().filter(|p| p.len() <= 4096);
    let mut image = DynamicImage::from_decoder(decoder).map_err(bad)?;
    image.apply_orientation(orientation);
    Ok(Picture { image, icc, upright: orientation == image::metadata::Orientation::NoTransforms })
}

fn see_through(image: &DynamicImage) -> bool {
    image.color().has_alpha() && image.to_rgba8().pixels().any(|p| p.0[3] != 255)
}

/// The picture on white: JPEG has no transparency.
fn flatten(image: &DynamicImage) -> RgbImage {
    if !image.color().has_alpha() {
        return image.to_rgb8();
    }
    let rgba = image.to_rgba8();
    RgbImage::from_fn(rgba.width(), rgba.height(), |x, y| {
        let [r, g, b, a] = rgba.get_pixel(x, y).0;
        let on_white = |c: u8| ((u32::from(c) * u32::from(a) + 255 * (255 - u32::from(a))) / 255) as u8;
        Rgb([on_white(r), on_white(g), on_white(b)])
    })
}

fn within(image: &DynamicImage, edge: u32) -> DynamicImage {
    if image.width().max(image.height()) <= edge {
        return image.clone();
    }
    image.resize(edge, edge, FilterType::CatmullRom)
}

fn jpeg(rgb: &RgbImage, quality: u8, icc: Option<&[u8]>) -> Res<Vec<u8>> {
    let mut out = Vec::new();
    let mut enc = JpegEncoder::new_with_quality(&mut out, quality);
    if let Some(icc) = icc {
        let _ = enc.set_icc_profile(icc.to_vec());
    }
    enc.write_image(rgb, rgb.width(), rgb.height(), image::ExtendedColorType::Rgb8)
        .map_err(|e| e.to_string())?;
    Ok(out)
}

/// A JPEG of at most `edge` pixels a side and `budget` bytes: lower quality first, then smaller.
fn jpeg_within(p: &Picture, edge: u32, budget: usize, best: u8) -> Res<Vec<u8>> {
    let mut edge = edge;
    loop {
        let rgb = flatten(&within(&p.image, edge));
        for quality in [best, 76, 66, 56] {
            let out = jpeg(&rgb, quality, p.icc.as_deref())?;
            if out.len() <= budget {
                return Ok(out);
            }
        }
        if edge <= 64 {
            return Err("could not make a preview of the picture".into());
        }
        edge = edge * 3 / 4;
    }
}

/// What a document shows of the original `bytes`: those very bytes when they are small enough.
/// See-through pictures stay PNG when that is, too.
fn screen(bytes: &[u8], p: &Picture) -> Res<Vec<u8>> {
    let (w, h) = (p.image.width(), p.image.height());
    let pixels = u64::from(w) * u64::from(h);
    if p.upright && w.max(h) <= SCREEN_EDGE && pixels <= SCREEN_PIXELS && bytes.len() <= SCREEN_BYTES {
        return Ok(bytes.to_vec());
    }
    let scale = (FITTED_PIXELS / pixels as f64).sqrt().min(1.0);
    let small = within(&p.image, SCREEN_EDGE.min((f64::from(w.max(h)) * scale) as u32));
    if see_through(&small) {
        let rgba = small.to_rgba8();
        let mut out = Vec::new();
        PngEncoder::new(&mut out)
            .write_image(&rgba, rgba.width(), rgba.height(), image::ExtendedColorType::Rgba8)
            .map_err(|e| e.to_string())?;
        if out.len() <= SCREEN_BYTES {
            return Ok(out);
        }
    }
    jpeg_within(&Picture { image: small, icc: p.icc.clone(), upright: true }, SCREEN_EDGE, SCREEN_BYTES, 92)
}

/// The JPEG's segments before its pixels: (marker, start of the 0xFF, payload).
fn segments(bytes: &[u8]) -> Vec<(u8, usize, &[u8])> {
    let mut out = Vec::new();
    if !bytes.starts_with(&[0xff, 0xd8]) {
        return out;
    }
    let mut at = 2;
    while let Some(&[0xff, marker, hi, lo]) = bytes.get(at..at + 4) {
        let len = usize::from(u16::from_be_bytes([hi, lo]));
        // Start of scan: pixels from here on.
        if marker == 0xda || len < 2 {
            break;
        }
        let Some(body) = bytes.get(at + 4..at + 2 + len) else { break };
        out.push((marker, at, body));
        at += 2 + len;
    }
    out
}

/// The preview with `r` in a comment segment, after the JFIF header (which must come first).
fn attach(preview: &[u8], r: &Reference) -> Res<Vec<u8>> {
    let body = json!({ "cid": r.cid, "key": hex(&r.key), "size": r.size }).to_string();
    let len = u16::try_from(2 + MAGIC.len() + body.len()).map_err(|_| "the storage id is too long")?;
    let at = match segments(preview).first() {
        Some((0xe0, at, jfif)) => at + 4 + jfif.len(),
        Some(_) => 2,
        None => return Err("the preview is not a JPEG".into()),
    };
    let mut out = Vec::with_capacity(preview.len() + 2 + usize::from(len));
    out.extend_from_slice(&preview[..at]);
    out.extend_from_slice(&[0xff, 0xfe]);
    out.extend_from_slice(&len.to_be_bytes());
    out.extend_from_slice(MAGIC);
    out.extend_from_slice(body.as_bytes());
    out.extend_from_slice(&preview[at..]);
    Ok(out)
}

/// The reference in an embedded picture, when it has a well-formed one.
fn find(embed: &[u8]) -> Option<Reference> {
    let body = segments(embed)
        .into_iter()
        .filter(|(marker, _, _)| *marker == 0xfe)
        .find_map(|(_, _, body)| body.strip_prefix(MAGIC))?;
    let v: Json = serde_json::from_slice(body).ok()?;
    let cid = v.get("cid")?.as_str()?;
    let size = v.get("size")?.as_u64()?;
    // The id becomes a file name here and an argument there: nothing but a plain id.
    let plain = (16..=128).contains(&cid.len()) && cid.bytes().all(|b| b.is_ascii_alphanumeric());
    if !plain || size == 0 || size > MAX_ORIGINAL {
        return None;
    }
    Some(Reference { cid: cid.into(), key: unhex(v.get("key")?.as_str()?)?, size })
}

fn hex(b: &[u8]) -> String {
    b.iter().map(|x| format!("{x:02x}")).collect()
}

fn unhex(s: &str) -> Option<[u8; 32]> {
    if s.len() != 64 || !s.is_ascii() {
        return None;
    }
    let mut out = [0; 32];
    for (i, o) in out.iter_mut().enumerate() {
        *o = u8::from_str_radix(&s[2 * i..2 * i + 2], 16).ok()?;
    }
    Some(out)
}

fn read(path: &Path, max: u64) -> Res<Vec<u8>> {
    let len = std::fs::metadata(path).map_err(|e| e.to_string())?.len();
    if len > max {
        return Err(format!("pictures are limited to {} MB", MAX_ORIGINAL / 1024 / 1024));
    }
    std::fs::read(path).map_err(|e| e.to_string())
}

/// Written whole or not at all: the screen rendering is a cache others read.
fn write(path: &Path, bytes: &[u8]) -> Res<()> {
    let part = path.with_extension("part");
    std::fs::write(&part, bytes).and_then(|()| std::fs::rename(&part, path)).map_err(|e| e.to_string())
}

/// The picture without what it says about its making: where and when it was taken, the camera
/// and its owner, captions, a phone's thumbnails and motion clip. A space is public, so nothing
/// goes in that the picture does not show. Its pixels are not touched; which way up it is stays.
fn clean(bytes: &[u8]) -> Res<Vec<u8>> {
    if bytes.starts_with(&[0xff, 0xd8]) {
        clean_jpeg(bytes)
    } else if bytes.starts_with(PNG) {
        clean_png(bytes)
    } else {
        Err("only PNG and JPEG pictures can be inserted".into())
    }
}

const PNG: &[u8] = b"\x89PNG\r\n\x1a\n";
const CUT: &str = "the picture's file is damaged";

fn clean_jpeg(bytes: &[u8]) -> Res<Vec<u8>> {
    let turned = ImageReader::with_format(Cursor::new(bytes), image::ImageFormat::Jpeg)
        .into_decoder()
        .and_then(|mut d| d.orientation())
        .map_or(1, |o| o.to_exif());
    let mut out = vec![0xff, 0xd8];
    let mut wrote_turned = turned == 1;
    let mut at = 2;
    loop {
        // Fill bytes may come before a marker.
        while bytes.get(at) == Some(&0xff) && bytes.get(at + 1) == Some(&0xff) {
            at += 1;
        }
        let Some(&[0xff, marker]) = bytes.get(at..at + 2) else { return Err(CUT.into()) };
        // The end. What a phone appends after it goes, too.
        if marker == 0xd9 {
            out.extend_from_slice(&[0xff, 0xd9]);
            return Ok(out);
        }
        if marker == 0x01 || (0xd0..=0xd7).contains(&marker) {
            at += 2;
            continue;
        }
        let len = bytes.get(at + 2..at + 4).map_or(0, |l| usize::from(u16::from_be_bytes([l[0], l[1]])));
        let end = at + 2 + len;
        let Some(body) = bytes.get(at + 4..end) else { return Err(CUT.into()) };
        // Kept: the JFIF header, the colour profile, Adobe's colour transform, and all that is
        // not an application's segment or a comment.
        let keep = match marker {
            0xe0 => body.starts_with(b"JFIF\0"),
            0xe2 => body.starts_with(b"ICC_PROFILE\0"),
            0xee => body.starts_with(b"Adobe"),
            0xe1..=0xef | 0xfe => false,
            _ => true,
        };
        if marker != 0xe0 && !wrote_turned {
            wrote_turned = true;
            out.extend_from_slice(&exif_turned(turned));
        }
        if keep {
            out.extend_from_slice(&bytes[at..end]);
        }
        at = end;
        if marker == 0xda {
            // The pixels, up to the next marker (0xff00 is a data byte, d0..d7 restarts).
            let more = bytes[at..]
                .windows(2)
                .position(|w| w[0] == 0xff && w[1] != 0 && !(0xd0..=0xd7).contains(&w[1]))
                .ok_or(CUT)?;
            out.extend_from_slice(&bytes[at..at + more]);
            at += more;
        }
    }
}

/// An Exif segment holding the orientation alone.
fn exif_turned(orientation: u8) -> Vec<u8> {
    let mut s = vec![0xff, 0xe1, 0, 34];
    s.extend_from_slice(b"Exif\0\0MM\0*\0\0\0\x08\0\x01\x01\x12\0\x03\0\0\0\x01\0");
    s.extend_from_slice(&[orientation, 0, 0, 0, 0, 0, 0]);
    s
}

fn clean_png(bytes: &[u8]) -> Res<Vec<u8>> {
    let mut out = PNG.to_vec();
    let mut at = PNG.len();
    loop {
        let Some(head) = bytes.get(at..at + 8) else { return Err(CUT.into()) };
        let len = u32::from_be_bytes([head[0], head[1], head[2], head[3]]) as usize;
        let Some(chunk) = bytes.get(at..at.saturating_add(len).saturating_add(12)) else { return Err(CUT.into()) };
        let kind = &head[4..8];
        if !matches!(kind, b"eXIf" | b"tEXt" | b"zTXt" | b"iTXt" | b"tIME") {
            out.extend_from_slice(chunk);
        }
        at += chunk.len();
        if kind == b"IEND" {
            return Ok(out);
        }
    }
}

fn prepare(original: &Path, sealed: &Path, screen_to: &Path) -> Res<NoolOriginal> {
    let bytes = clean(&read(original, MAX_ORIGINAL)?)?;
    let picture = decode(&bytes)?;
    let preview = jpeg_within(&picture, PREVIEW_EDGE, PREVIEW_BYTES - 1024, 84)?;
    write(screen_to, &screen(&bytes, &picture)?)?;
    let mut key = [0; 32];
    getrandom::getrandom(&mut key).map_err(|e| e.to_string())?;
    write(sealed, &seal(&key, &bytes)?)?;
    Ok(NoolOriginal { preview, key, size: bytes.len() as u64 })
}

fn open(embed: &[u8], sealed: &Path, screen_to: &Path) -> Res<()> {
    let r = find(embed).ok_or("the picture names no original")?;
    let bytes = unseal(&r.key, &read(sealed, r.size + TAG)?)?;
    write(screen_to, &screen(&bytes, &decode(&bytes)?)?)
}

// -- the C API (include/nool_host.h) ------------------------------------------------------------

fn guarded<T>(err: *mut c_char, cap: usize, f: impl FnOnce() -> Res<T>) -> Option<T> {
    match std::panic::catch_unwind(std::panic::AssertUnwindSafe(f)) {
        Ok(Ok(v)) => Some(v),
        Ok(Err(e)) => {
            write_err(err, cap, &e);
            None
        }
        Err(_) => {
            write_err(err, cap, "the picture could not be read");
            None
        }
    }
}

unsafe fn slice<'a>(p: *const u8, len: usize) -> &'a [u8] {
    if p.is_null() || len == 0 {
        return &[];
    }
    // SAFETY: the caller's buffer, valid for the call.
    unsafe { std::slice::from_raw_parts(p, len) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn nool_picture_clean(
    picture: *const u8,
    len: usize,
    out: *mut *mut u8,
    out_len: *mut usize,
    err: *mut c_char,
    cap: usize,
) -> c_int {
    if out.is_null() || out_len.is_null() {
        write_err(err, cap, "null argument");
        return 1;
    }
    // SAFETY: the caller's buffer.
    let picture = unsafe { slice(picture, len) };
    let Some(cleaned) = guarded(err, cap, || clean(picture)) else { return 1 };
    let boxed = cleaned.into_boxed_slice();
    // SAFETY: the caller's out-pointers.
    unsafe {
        *out_len = boxed.len();
        *out = Box::into_raw(boxed).cast::<u8>();
    }
    0
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn nool_original_prepare(
    original: *const c_char,
    sealed: *const c_char,
    screen: *const c_char,
    err: *mut c_char,
    cap: usize,
) -> *mut NoolOriginal {
    // SAFETY: the caller's strings.
    let paths = unsafe { (path(original), path(sealed), path(screen)) };
    let made = guarded(err, cap, || match paths {
        (Some(o), Some(s), Some(v)) => prepare(o, s, v),
        _ => Err("a path is missing or not UTF-8".into()),
    });
    made.map_or(std::ptr::null_mut(), |o| Box::into_raw(Box::new(o)))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn nool_original_embed(
    original: *const NoolOriginal,
    cid: *const c_char,
    out: *mut *mut u8,
    out_len: *mut usize,
    err: *mut c_char,
    cap: usize,
) -> c_int {
    if original.is_null() || cid.is_null() || out.is_null() || out_len.is_null() {
        write_err(err, cap, "null argument");
        return 1;
    }
    // SAFETY: a live original and the caller's string.
    let (o, cid) = unsafe { (&*original, CStr::from_ptr(cid).to_string_lossy().into_owned()) };
    let made = guarded(err, cap, || {
        let embed = attach(&o.preview, &Reference { cid, key: o.key, size: o.size })?;
        // What peers will read is what we meant, or nothing is embedded.
        find(&embed).ok_or("storage answered an id Nool cannot use")?;
        Ok(embed)
    });
    let Some(embed) = made else { return 1 };
    let boxed = embed.into_boxed_slice();
    // SAFETY: the caller's out-pointers.
    unsafe {
        *out_len = boxed.len();
        *out = Box::into_raw(boxed).cast::<u8>();
    }
    0
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn nool_original_free(original: *mut NoolOriginal) {
    if !original.is_null() {
        // SAFETY: from `nool_original_prepare`, freed once.
        drop(unsafe { Box::from_raw(original) });
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn nool_original_find(
    embed: *const u8,
    len: usize,
    cid: *mut c_char,
    cid_cap: usize,
    sealed_size: *mut u64,
) -> c_int {
    // SAFETY: the caller's buffer.
    let embed = unsafe { slice(embed, len) };
    let Some(r) = guarded(std::ptr::null_mut(), 0, || Ok(find(embed))).flatten() else { return 0 };
    if r.cid.len() >= cid_cap {
        return 0;
    }
    write_err(cid, cid_cap, &r.cid);
    if !sealed_size.is_null() {
        // SAFETY: the caller's out-pointer.
        unsafe { *sealed_size = r.size + TAG };
    }
    1
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn nool_original_open(
    embed: *const u8,
    len: usize,
    sealed: *const c_char,
    screen: *const c_char,
    err: *mut c_char,
    cap: usize,
) -> c_int {
    // SAFETY: the caller's buffer and strings.
    let (embed, paths) = unsafe { (slice(embed, len), (path(sealed), path(screen))) };
    let opened = guarded(err, cap, || match paths {
        (Some(s), Some(v)) => open(embed, s, v),
        _ => Err("a path is missing or not UTF-8".into()),
    });
    c_int::from(opened.is_none())
}

#[cfg(test)]
mod tests {
    use super::*;

    const CID: &str = "zDvZRwzmBtarGkY4g5CaA9RvweHNgtQaZxtdnhRG9fY4Hf8N1rcC";

    /// A detailed picture: smooth colour with grain, so it compresses like a photo.
    fn photo(w: u32, h: u32) -> DynamicImage {
        let mut s = 7u32;
        DynamicImage::ImageRgb8(RgbImage::from_fn(w, h, |x, y| {
            s = s.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            let grain = (s >> 27) as u8;
            Rgb([(x * 200 / w) as u8 + grain, (y * 200 / h) as u8 + grain, 90 + grain])
        }))
    }

    fn scratch(name: &str) -> std::path::PathBuf {
        let d = std::env::temp_dir().join(format!("nool-original-{}-{name}", std::process::id()));
        std::fs::create_dir_all(&d).unwrap();
        d
    }

    fn embed_of(o: &NoolOriginal) -> Vec<u8> {
        attach(&o.preview, &Reference { cid: CID.into(), key: o.key, size: o.size }).unwrap()
    }

    fn segment(marker: u8, body: &[u8]) -> Vec<u8> {
        let mut s = vec![0xff, marker];
        s.extend_from_slice(&(body.len() as u16 + 2).to_be_bytes());
        s.extend_from_slice(body);
        s
    }

    fn holds(bytes: &[u8], what: &[u8]) -> bool {
        bytes.windows(what.len()).any(|w| w == what)
    }

    #[test]
    fn a_photo_goes_in_without_its_location() {
        let plain = jpeg(&photo(64, 48).to_rgb8(), 90, Some(b"a colour profile")).unwrap();
        // As a phone writes it: turned, with a position, a maker's caption, and a clip after.
        let mut exif = b"Exif\0\0MM\0*\0\0\0\x08\0\x02\x01\x12\0\x03\0\0\0\x01\0\x06\0\0".to_vec();
        exif.extend_from_slice(b"\x88\x25\0\x04\0\0\0\x01\0\0\0\x26\0\0\0\0GPS 52.5200N");
        let mut taken = plain[..2].to_vec();
        taken.extend(segment(0xe1, &exif));
        taken.extend(segment(0xe1, b"http://ns.adobe.com/xap/1.0/\0GPS again"));
        taken.extend(segment(0xe2, b"MPF\0GPS thumbnails"));
        taken.extend(segment(0xed, b"Photoshop 3.0\0GPS city"));
        taken.extend(segment(0xfe, b"GPS note"));
        taken.extend_from_slice(&plain[2..]);
        taken.extend_from_slice(b"GPS ftypmp42");
        let before = decode(&taken).unwrap();
        assert!(!before.upright);

        let cleaned = clean(&taken).unwrap();
        assert!(!holds(&cleaned, b"GPS"));
        let after = decode(&cleaned).unwrap();
        assert!(!after.upright, "still turned");
        assert_eq!(after.image, before.image);
        assert_eq!(after.icc, before.icc);
        assert!(after.icc.is_some());
        assert_eq!(clean(&cleaned).unwrap(), cleaned);
        // One with nothing to say is itself.
        assert_eq!(clean(&plain).unwrap(), plain);
        assert!(clean(&plain[..plain.len() - 2]).is_err());

        // What storage gets is cleaned as well.
        let d = scratch("clean");
        let (src, sealed, scr) = (d.join("in.jpg"), d.join("sealed"), d.join("mine"));
        std::fs::write(&src, &taken).unwrap();
        let o = prepare(&src, &sealed, &scr).unwrap();
        assert_eq!(unseal(&o.key, &std::fs::read(&sealed).unwrap()).unwrap(), cleaned);
        assert_eq!(o.size, cleaned.len() as u64);
        std::fs::remove_dir_all(&d).unwrap();
    }

    #[test]
    fn a_png_goes_in_without_its_notes() {
        let mut plain = Vec::new();
        photo(20, 10).write_to(&mut Cursor::new(&mut plain), image::ImageFormat::Png).unwrap();
        let chunk = |kind: &[u8], body: &[u8]| {
            let mut c = (body.len() as u32).to_be_bytes().to_vec();
            c.extend_from_slice(kind);
            c.extend_from_slice(body);
            c.extend_from_slice(&[0; 4]);
            c
        };
        let mut noted = plain[..33].to_vec(); // the signature and IHDR
        for kind in [b"tEXt", b"iTXt", b"zTXt", b"eXIf", b"tIME"] {
            noted.extend(chunk(kind, b"GPS"));
        }
        noted.extend_from_slice(&plain[33..]);
        noted.extend_from_slice(b"GPS after the end");
        assert_eq!(clean(&noted).unwrap(), plain);
        assert!(clean(&plain[..40]).is_err());
        assert!(clean(b"GIF89a").is_err());
        assert!(clean(&[b"\x89PNG\r\n\x1a\n".as_slice(), &[0xff; 8]].concat()).is_err());
    }

    #[test]
    fn a_big_photo_round_trips() {
        let d = scratch("round");
        let (src, sealed, scr, back) =
            (d.join("in.jpg"), d.join("sealed"), d.join("mine"), d.join("theirs"));
        let original = jpeg(&photo(4000, 3000).to_rgb8(), 95, None).unwrap();
        assert!(original.len() > 2 * 1024 * 1024);
        std::fs::write(&src, &original).unwrap();

        let o = prepare(&src, &sealed, &scr).unwrap();
        let embed = embed_of(&o);
        assert!(embed.len() <= PREVIEW_BYTES, "{} bytes", embed.len());
        let shown = decode(&embed).unwrap().image;
        assert!(shown.width() >= 700 && shown.width() * 3 == shown.height() * 4, "{}x{}", shown.width(), shown.height());

        // Nothing of the original is readable in what storage holds.
        let stored = std::fs::read(&sealed).unwrap();
        assert_eq!(stored.len() as u64, o.size + TAG);
        assert!(!stored.starts_with(&[0xff, 0xd8]));

        // Another peer has only the embed and the stored copy.
        open(&embed, &sealed, &back).unwrap();
        assert_eq!(std::fs::read(&back).unwrap(), std::fs::read(&scr).unwrap());
        let sharp = decode(&std::fs::read(&back).unwrap()).unwrap().image;
        assert!(sharp.width() > 2500 && sharp.width() < 2600, "{}", sharp.width());
        assert_eq!(unseal(&o.key, &stored).unwrap(), original);
        std::fs::remove_dir_all(&d).unwrap();
    }

    #[test]
    fn a_picture_within_the_limits_is_shown_as_it_is() {
        let bytes = jpeg(&photo(1800, 900).to_rgb8(), 90, None).unwrap();
        let p = decode(&bytes).unwrap();
        assert_eq!(screen(&bytes, &p).unwrap(), bytes);
        // One that has to be turned is drawn anew, upright.
        assert_ne!(screen(&bytes, &Picture { upright: false, ..p }).unwrap(), bytes);
    }

    #[test]
    fn a_tampered_copy_is_refused() {
        let d = scratch("tamper");
        let (src, sealed, scr) = (d.join("in.jpg"), d.join("sealed"), d.join("screen"));
        std::fs::write(&src, jpeg(&photo(900, 600).to_rgb8(), 90, None).unwrap()).unwrap();
        let o = prepare(&src, &sealed, &scr).unwrap();
        std::fs::remove_file(&scr).unwrap();
        let mut stored = std::fs::read(&sealed).unwrap();
        stored[100] ^= 1;
        std::fs::write(&sealed, &stored).unwrap();
        assert!(open(&embed_of(&o), &sealed, &scr).is_err());
        // Longer than the reference says: not even read.
        stored.push(0);
        std::fs::write(&sealed, &stored).unwrap();
        assert!(open(&embed_of(&o), &sealed, &scr).is_err());
        assert!(!scr.exists());
        std::fs::remove_dir_all(&d).unwrap();
    }

    #[test]
    fn only_well_formed_references_are_found() {
        let plain = jpeg(&photo(64, 64).to_rgb8(), 80, None).unwrap();
        assert_eq!(find(&plain), None);
        let good = Reference { cid: CID.into(), key: [3; 32], size: 1000 };
        let embed = attach(&plain, &good).unwrap();
        assert_eq!(find(&embed), Some(good.clone()));
        for cid in ["../../../../etc/passwd", "short", "", "zDvZRwzm/tarGkY4g5CaA9Rvwe"] {
            assert_eq!(find(&attach(&plain, &Reference { cid: cid.into(), ..good.clone() }).unwrap()), None);
        }
        for size in [0, MAX_ORIGINAL + 1, u64::MAX] {
            assert_eq!(find(&attach(&plain, &Reference { size, ..good.clone() }).unwrap()), None);
        }
        // Cut anywhere, or not a JPEG at all: no reference, no panic.
        for n in 0..embed.len().min(400) {
            let _ = find(&embed[..n]);
        }
        assert_eq!(find(b"\x89PNG\r\n\x1a\n0000"), None);
    }

    #[test]
    fn see_through_pictures_stay_see_through_on_screen() {
        let clear = DynamicImage::ImageRgba8(image::RgbaImage::from_fn(5000, 1000, |x, _| {
            image::Rgba([20, 90, 160, if x < 2500 { 0 } else { 255 }])
        }));
        let p = Picture { image: clear, icc: None, upright: true };
        let shown = decode(&screen(&[], &p).unwrap()).unwrap().image;
        assert_eq!((shown.width(), see_through(&shown)), (4096, true));
        // The preview is a JPEG: white where the picture is clear.
        let flat = decode(&jpeg_within(&p, PREVIEW_EDGE, PREVIEW_BYTES, 84).unwrap()).unwrap().image.to_rgb8();
        assert!(flat.get_pixel(10, 10).0.iter().all(|c| *c > 250));
    }

    #[test]
    fn noise_still_fits_the_preview() {
        let mut s = 1u32;
        let noise = DynamicImage::ImageRgb8(RgbImage::from_fn(2000, 2000, |_, _| {
            s = s.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            Rgb([(s >> 24) as u8, (s >> 16) as u8, (s >> 8) as u8])
        }));
        let out = jpeg_within(&Picture { image: noise, icc: None, upright: true }, PREVIEW_EDGE, PREVIEW_BYTES, 84).unwrap();
        assert!(out.len() <= PREVIEW_BYTES);
    }
}

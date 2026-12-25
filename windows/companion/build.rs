//! Puts the icon, the name that Windows shows for the app, and the manifest into the .exe.
//!
//! Writes the resource file itself, because that takes no resource compiler and so works on
//! every system that can build the companion.

use std::{env, fs, path::Path};

const NAME: &str = "MacRemote Companion";
const ICONS: [(u16, &str); 2] = [(64, "assets/icon-64.png"), (256, "assets/icon-256.png")];
const MANIFEST: &str = "assets/app.manifest";

// Kinds of resources.
const ICON: u16 = 3;
const ICON_GROUP: u16 = 14;
const VERSION: u16 = 16;
const MANIFEST_KIND: u16 = 24;

fn main() {
    println!("cargo:rerun-if-changed=build.rs");
    println!("cargo:rerun-if-changed=assets");
    if env::var_os("CARGO_CFG_WINDOWS").is_none() {
        return;
    }

    // Starts with an empty resource.
    let mut file = resource(0, 0, &[]);
    let mut group = words(&[0, 1, ICONS.len() as u16]);
    for (number, (size, path)) in (1..).zip(ICONS) {
        let image = fs::read(path).expect("the icon is there");
        // 0 stands for 256 pixels.
        group.extend([size as u8, size as u8, 0, 0]);
        group.extend(words(&[1, 32]));
        group.extend((image.len() as u32).to_le_bytes());
        group.extend(words(&[number]));
        file.extend(resource(ICON, number, &image));
    }
    file.extend(resource(ICON_GROUP, 1, &group));
    file.extend(resource(VERSION, 1, &version()));
    let manifest = fs::read(MANIFEST).expect("the manifest is there");
    file.extend(resource(MANIFEST_KIND, 1, &manifest));

    let path = Path::new(&env::var_os("OUT_DIR").expect("cargo sets it")).join("companion.res");
    fs::write(&path, file).expect("cargo's folder is writable");
    println!("cargo:rustc-link-arg-bins={}", path.display());
}

fn resource(kind: u16, id: u16, content: &[u8]) -> Vec<u8> {
    const HEADER_BYTES: u32 = 32;
    const US_ENGLISH: u16 = 0x0409;
    // The empty one at the start has no language.
    let language = if kind == 0 { 0 } else { US_ENGLISH };
    let mut resource = (content.len() as u32).to_le_bytes().to_vec();
    resource.extend(HEADER_BYTES.to_le_bytes());
    resource.extend(words(&[0xFFFF, kind, 0xFFFF, id]));
    resource.extend(words(&[0, 0, 0, language]));
    resource.extend([0; 8]);
    resource.extend(content);
    pad(&mut resource);
    resource
}

/// What Windows shows as the app's name, also when it asks about the firewall.
fn version() -> Vec<u8> {
    let version = env::var("CARGO_PKG_VERSION").expect("cargo sets it");
    let mut numbers = version
        .split('.')
        .map(|part| part.parse::<u16>().expect("a version like 1.2.3"));
    let mut next = || numbers.next().unwrap_or(0);
    let (major, minor, patch) = (next(), next(), next());

    let mut fixed = 0xFEEF_04BD_u32.to_le_bytes().to_vec();
    fixed.extend(0x0001_0000_u32.to_le_bytes());
    for _ in ["file", "product"] {
        fixed.extend(words(&[minor, major, 0, patch]));
    }
    // No flags, for Windows NT, an app, no date.
    for value in [0x3F_u32, 0, 0x0004_0004, 1, 0, 0, 0] {
        fixed.extend(value.to_le_bytes());
    }

    let texts = [
        ("CompanyName", "MacRemote"),
        ("FileDescription", NAME),
        ("FileVersion", &version),
        ("InternalName", "macremote-companion"),
        ("OriginalFilename", "macremote-companion.exe"),
        ("ProductName", NAME),
        ("ProductVersion", &version),
    ]
    .map(|(key, value)| {
        let value = wide(value);
        block(key, 1, value.len() as u16 / 2, &value, &[])
    });
    // US English in Unicode.
    let table = block("040904b0", 1, 0, &[], &texts);
    let strings = block("StringFileInfo", 1, 0, &[], &[table]);
    let translation = block("Translation", 0, 4, &words(&[0x0409, 0x04B0]), &[]);
    let variables = block("VarFileInfo", 1, 0, &[], &[translation]);
    let length = fixed.len() as u16;
    block("VS_VERSION_INFO", 0, length, &fixed, &[strings, variables])
}

/// One part of the version information, with the parts inside it.
fn block(key: &str, kind: u16, value_length: u16, value: &[u8], inside: &[Vec<u8>]) -> Vec<u8> {
    let mut block = words(&[0, value_length, kind]);
    block.extend(wide(key));
    pad(&mut block);
    block.extend(value);
    for part in inside {
        pad(&mut block);
        block.extend(part);
    }
    let length = block.len() as u16;
    block[..2].copy_from_slice(&length.to_le_bytes());
    block
}

fn words(words: &[u16]) -> Vec<u8> {
    words.iter().flat_map(|word| word.to_le_bytes()).collect()
}

fn wide(text: &str) -> Vec<u8> {
    let units: Vec<u16> = text.encode_utf16().chain([0]).collect();
    words(&units)
}

fn pad(bytes: &mut Vec<u8>) {
    bytes.resize(bytes.len().next_multiple_of(4), 0);
}

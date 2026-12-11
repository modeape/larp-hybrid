use object::LittleEndian as LE;
use object::Object;
use object::pe::{self, ImageNtHeaders64};
use object::read::pe::{
    ExportTarget, ImageNtHeaders, ImageOptionalHeader, Import, ImportTable, ImportThunkList,
    PeFile64,
};

use crate::layout::{self, dir};
use crate::{MACHINE_AMD64, PeError};

/// Everything we need to know about a PE32+ image, extracted in one pass.
#[derive(Debug, Clone)]
pub struct ImageInfo {
    pub machine: u16,
    /// `IMAGE_FILE_HEADER::Characteristics`.
    pub characteristics: u16,
    pub timestamp: u32,
    pub subsystem: u16,
    /// `IMAGE_OPTIONAL_HEADER64::DllCharacteristics`.
    pub dll_characteristics: u16,
    pub image_base: u64,
    pub size_of_image: u32,
    pub entry_rva: u32,
    pub stack_reserve: u64,
    pub stack_commit: u64,
    pub sections: Vec<SectionInfo>,
    pub imports: Vec<ImportModule>,
    pub delay_imports: Vec<ImportModule>,
    pub exports: Vec<ExportInfo>,
    pub tls: Option<TlsInfo>,
    pub has_relocations: bool,
    pub has_exception_table: bool,
    pub has_load_config: bool,
    pub codeview: Option<CodeViewInfo>,
}

#[derive(Debug, Clone)]
pub struct SectionInfo {
    pub name: String,
    pub rva: u32,
    pub virtual_size: u32,
    pub file_offset: u32,
    pub file_size: u32,
    pub characteristics: u32,
}

/// One imported DLL and the functions taken from it.
#[derive(Debug, Clone)]
pub struct ImportModule {
    /// DLL name exactly as written in the image (case preserved).
    pub dll: String,
    pub entries: Vec<ImportEntry>,
}

#[derive(Debug, Clone)]
pub struct ImportEntry {
    pub symbol: ImportSymbol,
    /// RVA of the 8-byte IAT slot the loader must fill in.
    pub iat_slot_rva: u32,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub enum ImportSymbol {
    Name { hint: u16, name: String },
    Ordinal(u16),
}

impl std::fmt::Display for ImportSymbol {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            ImportSymbol::Name { name, .. } => f.write_str(name),
            ImportSymbol::Ordinal(o) => write!(f, "#{o}"),
        }
    }
}

#[derive(Debug, Clone)]
pub struct ExportInfo {
    pub name: Option<String>,
    pub ordinal: u16,
    /// `None` for forwarded exports.
    pub rva: Option<u32>,
    /// `"dll.name"` or `"dll.#ordinal"` for forwarded exports.
    pub forward: Option<String>,
}

#[derive(Debug, Clone)]
pub struct TlsInfo {
    /// RVA of `IMAGE_TLS_DIRECTORY64`.
    pub directory_rva: u32,
    /// VA (at the preferred base) of the callback array, 0 if none.
    pub callbacks_va: u64,
    /// Callback RVAs, in call order.
    pub callback_rvas: Vec<u32>,
}

/// CodeView (RSDS) record: identifies the exact build that produced an image.
#[derive(Debug, Clone)]
pub struct CodeViewInfo {
    pub pdb_path: String,
    pub guid: [u8; 16],
    pub age: u32,
}

impl CodeViewInfo {
    /// The key symbol servers use: GUID (Windows byte order) + age.
    pub fn symbol_key(&self) -> String {
        let g = &self.guid;
        let d1 = u32::from_le_bytes([g[0], g[1], g[2], g[3]]);
        let d2 = u16::from_le_bytes([g[4], g[5]]);
        let d3 = u16::from_le_bytes([g[6], g[7]]);
        let mut s = format!("{d1:08X}{d2:04X}{d3:04X}");
        for b in &g[8..] {
            s.push_str(&format!("{b:02X}"));
        }
        s.push_str(&format!("{:X}", self.age));
        s
    }
}

/// Upper bound on TLS callbacks we are willing to walk (defends against garbage).
const MAX_TLS_CALLBACKS: usize = 1024;

impl ImageInfo {
    /// Parses a complete PE32+ x86-64 image from its file bytes.
    pub fn parse(data: &[u8]) -> Result<Self, PeError> {
        let kind = object::FileKind::parse(data)?;
        if kind != object::FileKind::Pe64 {
            return Err(PeError::Unsupported(format!(
                "expected PE32+, found {kind:?}"
            )));
        }
        let file = PeFile64::parse(data)?;
        let nt = file.nt_headers();
        let fh = nt.file_header();
        let opt = nt.optional_header();

        let machine = fh.machine.get(LE).0;
        if machine != MACHINE_AMD64 {
            return Err(PeError::Unsupported(format!(
                "machine 0x{machine:04x} is not AMD64"
            )));
        }

        let size_of_image = opt.size_of_image();

        // 0 means "no entry point" (the loader clears it for patched images);
        // a nonzero entry RVA must lie strictly inside the image.
        let entry_rva = opt.address_of_entry_point();
        if entry_rva != 0 && entry_rva >= size_of_image {
            return Err(PeError::Malformed(format!(
                "entry point RVA {entry_rva:#x} is outside the image (SizeOfImage {size_of_image:#x})"
            )));
        }

        let sections: Vec<SectionInfo> = file
            .section_table()
            .iter()
            .map(|s| SectionInfo {
                name: String::from_utf8_lossy(s.raw_name()).into_owned(),
                rva: s.virtual_address.get(LE),
                virtual_size: s.virtual_size.get(LE),
                file_offset: s.pointer_to_raw_data.get(LE),
                file_size: s.size_of_raw_data.get(LE),
                characteristics: s.characteristics.get(LE).0,
            })
            .collect();
        validate_section_ranges(&sections, size_of_image, data.len())?;

        let dir_present = |index: usize| {
            file.data_directory(index)
                .is_some_and(|d| d.virtual_address.get(LE) != 0 && d.size.get(LE) != 0)
        };

        let imports = match file.import_table()? {
            Some(table) => parse_imports(&table, size_of_image)?,
            None => Vec::new(),
        };
        let delay_imports = parse_delay_imports(&file, size_of_image)?;
        let exports = parse_exports(&file, size_of_image)?;
        let tls = parse_tls(&file, &sections, data, opt.image_base(), size_of_image)?;
        let codeview = file.pdb_info()?.map(|cv| CodeViewInfo {
            pdb_path: String::from_utf8_lossy(cv.path()).into_owned(),
            guid: cv.guid(),
            age: cv.age(),
        });

        Ok(ImageInfo {
            machine,
            characteristics: fh.characteristics.get(LE).0,
            timestamp: fh.time_date_stamp.get(LE),
            subsystem: opt.subsystem().0,
            dll_characteristics: opt.dll_characteristics().0,
            image_base: opt.image_base(),
            size_of_image,
            entry_rva,
            stack_reserve: opt.size_of_stack_reserve(),
            stack_commit: opt.size_of_stack_commit(),
            sections,
            imports,
            delay_imports,
            exports,
            tls,
            has_relocations: dir_present(dir::BASERELOC)
                && !has_flag(
                    fh.characteristics.get(LE).0,
                    layout::file_flags::RELOCS_STRIPPED,
                ),
            has_exception_table: dir_present(dir::EXCEPTION),
            has_load_config: dir_present(dir::LOAD_CONFIG),
            codeview,
        })
    }

    pub fn is_dll(&self) -> bool {
        has_flag(self.characteristics, layout::file_flags::DLL)
    }

    /// Maps an RVA to an offset in the file, if it is backed by file data.
    pub fn rva_to_file_offset(&self, rva: u32) -> Option<u32> {
        file_range(&self.sections, rva).map(|(offset, _)| offset)
    }

    pub fn import_count(&self) -> usize {
        self.imports.iter().map(|m| m.entries.len()).sum()
    }

    pub fn subsystem_name(&self) -> &'static str {
        use layout::subsystem::*;
        match self.subsystem {
            WINDOWS_GUI => "windows-gui",
            WINDOWS_CUI => "windows-cui",
            XBOX => "xbox",
            XBOX_CODE_CATALOG => "xbox-code-catalog",
            _ => "other",
        }
    }
}

/// The file offset of `rva` and how many bytes of its section's file data
/// follow it, if `rva` is backed by file data.
fn file_range(sections: &[SectionInfo], rva: u32) -> Option<(u32, u32)> {
    sections.iter().find_map(|s| {
        let delta = rva.checked_sub(s.rva)?;
        // Raw data may be padded past the virtual size; that padding is
        // not part of the section in memory.
        let backed = match s.virtual_size {
            0 => s.file_size,
            vs => vs.min(s.file_size),
        };
        // Header values are untrusted: an offset near 4 GiB overflows.
        (delta < backed).then(|| Some((s.file_offset.checked_add(delta)?, backed - delta)))?
    })
}

/// The file data at `rva` to the end of its section, mapped as
/// [`ImageInfo::rva_to_file_offset`] maps it.
fn data_at<'a>(sections: &[SectionInfo], data: &'a [u8], rva: u32) -> Option<&'a [u8]> {
    let (offset, len) = file_range(sections, rva)?;
    let start = usize::try_from(offset).ok()?;
    data.get(start..start.checked_add(usize::try_from(len).ok()?)?)
}

fn validate_section_ranges(
    sections: &[SectionInfo],
    size_of_image: u32,
    data_len: usize,
) -> Result<(), PeError> {
    for section in sections {
        // Match rva_to_file_offset: raw padding beyond a nonzero VirtualSize is
        // not mapped, while a zero VirtualSize falls back to SizeOfRawData.
        let mapped_size = if section.virtual_size == 0 {
            section.file_size
        } else {
            section.virtual_size
        };
        let end = section.rva.checked_add(mapped_size).ok_or_else(|| {
            PeError::Malformed(format!(
                "section {} RVA range at {:#x} with size {mapped_size:#x} overflows",
                section.name, section.rva
            ))
        })?;
        if end > size_of_image {
            return Err(PeError::Malformed(format!(
                "section {} RVA range {:#x}..{end:#x} exceeds SizeOfImage {size_of_image:#x}",
                section.name, section.rva
            )));
        }
        // The raw bytes backing the section must also lie in the file buffer,
        // not merely have a mapped extent inside the image. An empty range
        // is read by nobody (`rva_to_file_offset` returns `None` for a
        // zero backed size), and linkers may leave `PointerToRawData`
        // meaningless when `SizeOfRawData` is 0, so only sections that
        // back bytes are checked.
        if section.file_size != 0 {
            let raw_end = usize::try_from(section.file_offset)
                .ok()
                .and_then(|offset| offset.checked_add(section.file_size as usize))
                .ok_or_else(|| {
                    PeError::Malformed(format!(
                        "section {} raw range at {:#x} with size {:#x} overflows",
                        section.name, section.file_offset, section.file_size
                    ))
                })?;
            if raw_end > data_len {
                return Err(PeError::Malformed(format!(
                    "section {} raw range {:#x}..{raw_end:#x} exceeds file size {data_len:#x}",
                    section.name, section.file_offset
                )));
            }
        }
    }
    Ok(())
}

fn has_flag(value: u16, flag: u16) -> bool {
    value & flag != 0
}

fn utf8(bytes: &[u8]) -> String {
    String::from_utf8_lossy(bytes).into_owned()
}

fn convert_import(import: Import<'_>) -> ImportSymbol {
    match import {
        Import::Ordinal(o) => ImportSymbol::Ordinal(o),
        Import::Name(hint, name) => ImportSymbol::Name {
            hint,
            name: utf8(name),
        },
    }
}

fn parse_imports(
    table: &ImportTable<'_>,
    size_of_image: u32,
) -> Result<Vec<ImportModule>, PeError> {
    let mut modules = Vec::new();
    let mut descriptors = table.descriptors()?;
    while let Some(desc) = descriptors.next()? {
        let iat_rva = desc.first_thunk.get(LE);
        // Prefer the unbound name table; fall back to the IAT for old linkers.
        let int_rva = match desc.original_first_thunk.get(LE) {
            0 => iat_rva,
            rva => rva,
        };
        modules.push(ImportModule {
            dll: utf8(table.name(desc.name.get(LE))?),
            entries: entries(table.thunks(int_rva)?, iat_rva, size_of_image, |t| {
                table.import::<ImageNtHeaders64>(t)
            })?,
        });
    }
    Ok(modules)
}

fn parse_delay_imports(
    file: &PeFile64<'_>,
    size_of_image: u32,
) -> Result<Vec<ImportModule>, PeError> {
    let Some(table) = file.delay_load_import_table()? else {
        return Ok(Vec::new());
    };
    let mut modules = Vec::new();
    let mut descriptors = table.descriptors()?;
    while let Some(desc) = descriptors.next()? {
        modules.push(ImportModule {
            dll: utf8(table.name(desc.dll_name_rva.get(LE))?),
            entries: entries(
                table.thunks(desc.import_name_table_rva.get(LE))?,
                desc.import_address_table_rva.get(LE),
                size_of_image,
                |t| table.import::<ImageNtHeaders64>(t),
            )?,
        });
    }
    Ok(modules)
}

/// Pairs each name-table entry with its IAT slot. The IAT RVA is not checked
/// by `object`, so every slot is checked to lie inside the image here.
fn entries<'data>(
    mut thunks: ImportThunkList<'data>,
    iat_rva: u32,
    size_of_image: u32,
    import: impl Fn(pe::ImageThunkData64) -> object::read::Result<Import<'data>>,
) -> Result<Vec<ImportEntry>, PeError> {
    let mut entries = Vec::new();
    while let Some(thunk) = thunks.next::<ImageNtHeaders64>()? {
        let iat_slot_rva = u32::try_from(entries.len() * 8)
            .ok()
            .and_then(|offset| iat_rva.checked_add(offset))
            .filter(|&rva| rva.checked_add(8).is_some_and(|end| end <= size_of_image))
            .ok_or_else(|| {
                PeError::Malformed(format!("IAT at {iat_rva:#x} runs outside the image"))
            })?;
        entries.push(ImportEntry {
            symbol: convert_import(import(thunk)?),
            iat_slot_rva,
        });
    }
    Ok(entries)
}

fn parse_exports(file: &PeFile64<'_>, size_of_image: u32) -> Result<Vec<ExportInfo>, PeError> {
    // Header values are untrusted: the declared export directory span must
    // lie inside the image before `object` is asked to walk it. `object`
    // already refuses the malformed directories we can build, so this is
    // defence in depth for future callers rather than a reachable rejection.
    if let Some(dd) = file.data_directory(pe::IMAGE_DIRECTORY_ENTRY_EXPORT) {
        let directory_rva = dd.virtual_address.get(LE);
        let directory_size = dd.size.get(LE);
        if directory_rva != 0 {
            let directory_end = directory_rva.checked_add(directory_size).ok_or_else(|| {
                PeError::Malformed(format!(
                    "export directory RVA {directory_rva:#x} + size {directory_size:#x} overflows image bounds"
                ))
            })?;
            if directory_end > size_of_image {
                return Err(PeError::Malformed(format!(
                    "export directory {directory_rva:#x}..{directory_end:#x} is outside the image (size {size_of_image:#x})"
                )));
            }
        }
    }
    let Some(table) = file.export_table()? else {
        return Ok(Vec::new());
    };
    let exports = table.exports()?;
    // Header values are untrusted: an export address is an RVA into the
    // image, so a target at or past `SizeOfImage` cannot be real. Checked
    // before the map so a malformed table fails the parse instead of
    // handing consumers an address no section backs.
    for export in &exports {
        if let ExportTarget::Address(rva) = export.target
            && rva >= size_of_image
        {
            return Err(PeError::Malformed(format!(
                "export #{} address {rva:#x} is outside the image (size {size_of_image:#x})",
                export.ordinal.0
            )));
        }
    }
    Ok(exports
        .into_iter()
        // An address of 0 marks an unused slot in the address table (a gap
        // in the ordinals), not an export at the image base.
        .filter(|e| !matches!(e.target, ExportTarget::Address(0)))
        .map(|e| {
            let (rva, forward) = match e.target {
                ExportTarget::Address(rva) => (Some(rva), None),
                ExportTarget::ForwardByName(d, n) => {
                    (None, Some(format!("{}.{}", utf8(d), utf8(n))))
                }
                ExportTarget::ForwardByOrdinal(d, o) => {
                    (None, Some(format!("{}.#{}", utf8(d), o.0)))
                }
            };
            ExportInfo {
                name: e.name.map(utf8),
                ordinal: e.ordinal.0,
                rva,
                forward,
            }
        })
        .collect())
}

fn parse_tls(
    file: &PeFile64<'_>,
    sections: &[SectionInfo],
    data: &[u8],
    image_base: u64,
    size_of_image: u32,
) -> Result<Option<TlsInfo>, PeError> {
    let Some(dd) = file.data_directory(pe::IMAGE_DIRECTORY_ENTRY_TLS) else {
        return Ok(None);
    };
    let directory_rva = dd.virtual_address.get(LE);
    if directory_rva == 0 {
        return Ok(None);
    }
    // The section table as this crate maps it (a zero VirtualSize falls back
    // to SizeOfRawData), not `object`'s `pe_data_at`, which maps nothing of
    // such a section.
    let tls = data_at(sections, data, directory_rva)
        .ok_or_else(|| PeError::Malformed("TLS directory outside of sections".into()))?;
    let callbacks_va = layout::read_u64(tls, layout::TLS64_ADDRESS_OF_CALLBACKS)
        .ok_or_else(|| PeError::Malformed("truncated TLS directory".into()))?;

    let mut callback_rvas = Vec::new();
    if callbacks_va != 0 {
        let array_rva = va_to_rva(callbacks_va, image_base)?;
        let array = data_at(sections, data, array_rva)
            .ok_or_else(|| PeError::Malformed("TLS callback array outside of sections".into()))?;
        for slot in array.as_chunks::<8>().0.iter().take(MAX_TLS_CALLBACKS) {
            let va = u64::from_le_bytes(*slot);
            if va == 0 {
                break;
            }
            // Header values are untrusted: the callback RVA must lie inside
            // the image, not merely be convertible from a VA.
            let rva = va_to_rva(va, image_base)?;
            if rva >= size_of_image {
                return Err(PeError::Malformed(format!(
                    "TLS callback RVA {rva:#x} is outside the image (size {size_of_image:#x})"
                )));
            }
            callback_rvas.push(rva);
        }
        // `.take(MAX_TLS_CALLBACKS)` above would silently drop a longer
        // array. Peek the next slot instead: a nonzero entry there means
        // the real array continues past the limit we are willing to walk.
        if callback_rvas.len() == MAX_TLS_CALLBACKS
            && let Some(slot) = array.as_chunks::<8>().0.get(MAX_TLS_CALLBACKS)
            && u64::from_le_bytes(*slot) != 0
        {
            return Err(PeError::Malformed(format!(
                "TLS callback array has more than {MAX_TLS_CALLBACKS} callbacks"
            )));
        }
    }
    Ok(Some(TlsInfo {
        directory_rva,
        callbacks_va,
        callback_rvas,
    }))
}

fn va_to_rva(va: u64, image_base: u64) -> Result<u32, PeError> {
    va.checked_sub(image_base)
        .and_then(|rva| u32::try_from(rva).ok())
        .ok_or_else(|| PeError::Malformed(format!("VA 0x{va:x} is outside the image")))
}

#[cfg(test)]
mod tests {
    use super::*;

    const IMAGE_BASE: u64 = 0x140_000_000;
    const SIZE_OF_IMAGE: u32 = 0x2000;

    /// Builds a minimal PE32+ whose TLS directory's callback array has
    /// `first_callback_va` in its first slot, followed by a null terminator.
    fn build_pe_with_tls_callback(first_callback_va: u64) -> Vec<u8> {
        let mut data = vec![0u8; 0x400];
        data[0] = b'M';
        data[1] = b'Z';
        data[0x3C..0x40].copy_from_slice(&0x80u32.to_le_bytes()); // e_lfanew

        data[0x80..0x84].copy_from_slice(b"PE\0\0");
        // File header at 0x84.
        data[0x84..0x86].copy_from_slice(&MACHINE_AMD64.to_le_bytes());
        data[0x86..0x88].copy_from_slice(&1u16.to_le_bytes()); // NumberOfSections
        data[0x94..0x96].copy_from_slice(&240u16.to_le_bytes()); // SizeOfOptionalHeader

        // Optional header at 0x98.
        let opt = 0x98;
        data[opt..opt + 2].copy_from_slice(&0x20Bu16.to_le_bytes()); // Magic (PE32+)
        data[opt + 16..opt + 20].copy_from_slice(&0x1000u32.to_le_bytes()); // entry point
        data[opt + 24..opt + 32].copy_from_slice(&IMAGE_BASE.to_le_bytes());
        data[opt + 32..opt + 36].copy_from_slice(&0x1000u32.to_le_bytes()); // SectionAlignment
        data[opt + 36..opt + 40].copy_from_slice(&0x200u32.to_le_bytes()); // FileAlignment
        data[opt + 56..opt + 60].copy_from_slice(&SIZE_OF_IMAGE.to_le_bytes());
        data[opt + 60..opt + 64].copy_from_slice(&0x200u32.to_le_bytes()); // SizeOfHeaders
        data[opt + 68..opt + 70].copy_from_slice(&3u16.to_le_bytes()); // Subsystem (CUI)
        data[opt + 108..opt + 112].copy_from_slice(&16u32.to_le_bytes()); // NumberOfRvaAndSizes
        // TLS data directory (index 9).
        let tls_dir = opt + 112 + 9 * 8;
        data[tls_dir..tls_dir + 4].copy_from_slice(&0x1000u32.to_le_bytes()); // rva
        data[tls_dir + 4..tls_dir + 8].copy_from_slice(&0x28u32.to_le_bytes()); // size

        // Section header at 0x188: one ".tls" section, RVA 0x1000, file 0x200.
        let sh = 0x188;
        data[sh..sh + 4].copy_from_slice(b".tls");
        data[sh + 8..sh + 12].copy_from_slice(&0x1000u32.to_le_bytes()); // VirtualSize
        data[sh + 12..sh + 16].copy_from_slice(&0x1000u32.to_le_bytes()); // VirtualAddress
        data[sh + 16..sh + 20].copy_from_slice(&0x200u32.to_le_bytes()); // SizeOfRawData
        data[sh + 20..sh + 24].copy_from_slice(&0x200u32.to_le_bytes()); // PointerToRawData

        // TLS directory at file offset 0x200 (RVA 0x1000); callback array at
        // RVA 0x1100 (file offset 0x300).
        let callbacks = 0x200 + layout::TLS64_ADDRESS_OF_CALLBACKS;
        data[callbacks..callbacks + 8].copy_from_slice(&(IMAGE_BASE + 0x1100).to_le_bytes());

        // Callback array: first slot, then a null terminator.
        data[0x300..0x308].copy_from_slice(&first_callback_va.to_le_bytes());
        data
    }

    /// Builds a minimal PE32+ with one named export. The export directory
    /// struct is placed at `directory_rva` when it fits in the section, with
    /// the address/name/ordinal tables and strings immediately after it.
    /// The section spans RVA 0x1000..0x2000 backed by the whole file past
    /// the headers, and `SizeOfImage` is 0x2000.
    fn build_pe_with_export_directory(directory_rva: u32, directory_size: u32) -> Vec<u8> {
        const SECTION_HEADER: usize = 0x188;
        const OPTIONAL_HEADER: usize = 0x98;

        fn at(rva: u32, len: usize, data_len: usize) -> Option<usize> {
            let at = usize::try_from(rva.checked_sub(0x1000)?)
                .ok()?
                .checked_add(0x200)?;
            at.checked_add(len).filter(|&end| end <= data_len)?;
            Some(at)
        }

        let mut data = build_pe_with_tls_callback(0);
        data.resize(0x1200, 0);
        // Section raw data now covers RVA 0x1000..0x2000 and ends at EOF.
        data[SECTION_HEADER + 16..SECTION_HEADER + 20].copy_from_slice(&0x1000u32.to_le_bytes()); // SizeOfRawData
        // No TLS directory.
        let tls_dir = OPTIONAL_HEADER + 112 + 9 * 8;
        data[tls_dir..tls_dir + 8].fill(0);
        // Export data directory (index 0).
        let export_dir = OPTIONAL_HEADER + 112;
        data[export_dir..export_dir + 4].copy_from_slice(&directory_rva.to_le_bytes());
        data[export_dir + 4..export_dir + 8].copy_from_slice(&directory_size.to_le_bytes());

        // Tables immediately after the 40-byte directory struct. The single
        // exported function lives at RVA 0x1200, outside the directory span
        // used by the valid cases so `object` does not read it as a forwarder.
        let tables = directory_rva.checked_add(40);
        let functions_rva = tables;
        let names_rva = tables.and_then(|rva| rva.checked_add(4));
        let ordinals_rva = tables.and_then(|rva| rva.checked_add(8));
        let export_name_rva = tables.and_then(|rva| rva.checked_add(10));
        let dll_name_rva = export_name_rva.and_then(|rva| rva.checked_add(5));

        if let Some(dir_at) = at(directory_rva, 40, data.len()) {
            let dir = &mut data[dir_at..dir_at + 40];
            if let Some(rva) = dll_name_rva {
                dir[12..16].copy_from_slice(&rva.to_le_bytes()); // Name
            }
            dir[16..20].copy_from_slice(&1u32.to_le_bytes()); // Base
            dir[20..24].copy_from_slice(&1u32.to_le_bytes()); // NumberOfFunctions
            dir[24..28].copy_from_slice(&1u32.to_le_bytes()); // NumberOfNames
            if let Some(rva) = functions_rva {
                dir[28..32].copy_from_slice(&rva.to_le_bytes()); // AddressOfFunctions
            }
            if let Some(rva) = names_rva {
                dir[32..36].copy_from_slice(&rva.to_le_bytes()); // AddressOfNames
            }
            if let Some(rva) = ordinals_rva {
                dir[36..40].copy_from_slice(&rva.to_le_bytes()); // AddressOfNameOrdinals
            }
        }
        if let Some(rva) = functions_rva
            && let Some(at) = at(rva, 4, data.len())
        {
            data[at..at + 4].copy_from_slice(&0x1200u32.to_le_bytes());
        }
        if let Some(rva) = names_rva
            && let Some(name_rva) = export_name_rva
            && let Some(at) = at(rva, 4, data.len())
        {
            data[at..at + 4].copy_from_slice(&name_rva.to_le_bytes());
        }
        if let Some(rva) = export_name_rva
            && let Some(at) = at(rva, 5, data.len())
        {
            data[at..at + 5].copy_from_slice(b"Func\0");
        }
        if let Some(rva) = dll_name_rva
            && let Some(at) = at(rva, 9, data.len())
        {
            data[at..at + 9].copy_from_slice(b"test.dll\0");
        }
        data
    }

    /// Builds a minimal PE32+ image: DOS header, NT headers (machine 0x8664,
    /// one `.text` section) and an optional header with the given
    /// `size_of_image` and `address_of_entry_point`. All data directories are
    /// empty, so parsing exercises only the header path.
    fn minimal_image(size_of_image: u32, address_of_entry_point: u32) -> Vec<u8> {
        let mut data = vec![0u8; 0x300];

        // DOS header: "MZ" + e_lfanew at 0x3C pointing at the NT headers.
        data[0] = b'M';
        data[1] = b'Z';
        data[0x3C..0x40].copy_from_slice(&0x40u32.to_le_bytes());

        // NT headers at 0x40: signature + file header.
        data[0x40..0x44].copy_from_slice(b"PE\0\0");
        data[0x44..0x46].copy_from_slice(&MACHINE_AMD64.to_le_bytes()); // Machine
        data[0x46..0x48].copy_from_slice(&1u16.to_le_bytes()); // NumberOfSections
        data[0x54..0x56].copy_from_slice(&0x00F0u16.to_le_bytes()); // SizeOfOptionalHeader
        data[0x56..0x58].copy_from_slice(&0u16.to_le_bytes()); // Characteristics

        // Optional header at 0x58 (PE32+).
        data[0x58..0x5A].copy_from_slice(&0x020bu16.to_le_bytes()); // Magic
        data[0x68..0x6C].copy_from_slice(&address_of_entry_point.to_le_bytes());
        data[0x70..0x78].copy_from_slice(&0x140000000u64.to_le_bytes()); // ImageBase
        data[0x78..0x7C].copy_from_slice(&0x1000u32.to_le_bytes()); // SectionAlignment
        data[0x7C..0x80].copy_from_slice(&0x200u32.to_le_bytes()); // FileAlignment
        data[0x90..0x94].copy_from_slice(&size_of_image.to_le_bytes()); // SizeOfImage
        data[0x94..0x98].copy_from_slice(&0x200u32.to_le_bytes()); // SizeOfHeaders
        data[0x9C..0x9E].copy_from_slice(&3u16.to_le_bytes()); // Subsystem: CUI
        data[0xC4..0xC8].copy_from_slice(&16u32.to_le_bytes()); // NumberOfRvaAndSizes

        // One section at 0x148: .text at RVA 0x1000, no raw data.
        data[0x148..0x150].copy_from_slice(b".text\0\0\0");
        data[0x150..0x154].copy_from_slice(&0x1000u32.to_le_bytes()); // VirtualSize
        data[0x154..0x158].copy_from_slice(&0x1000u32.to_le_bytes()); // VirtualAddress

        data
    }
    #[test]
    fn tls_callback_rva_outside_image_is_rejected() {
        let data = build_pe_with_tls_callback(IMAGE_BASE + 0xF000_0000);
        let err = ImageInfo::parse(&data)
            .expect_err("callback RVA beyond size_of_image must be rejected");
        assert!(
            matches!(err, PeError::Malformed(_)),
            "expected Malformed, got {err:?}"
        );
    }

    #[test]
    fn tls_callback_rva_inside_image_parses() {
        let data = build_pe_with_tls_callback(IMAGE_BASE + 0x1200);
        let info = ImageInfo::parse(&data).expect("in-image callback RVA must parse");
        let tls = info.tls.expect("TLS directory present");
        assert_eq!(tls.callback_rvas, vec![0x1200]);
    }

    #[test]
    fn section_virtual_extent_past_image_is_rejected() {
        let mut data = build_pe_with_tls_callback(IMAGE_BASE + 0x1200);
        const SECTION_HEADER: usize = 0x188;
        data[SECTION_HEADER + 8..SECTION_HEADER + 12].copy_from_slice(&0x1001u32.to_le_bytes());

        let err = ImageInfo::parse(&data)
            .expect_err("section virtual extent beyond SizeOfImage must be rejected");
        assert!(
            matches!(err, PeError::Malformed(_)),
            "expected Malformed, got {err:?}"
        );
    }

    #[test]
    fn nonzero_virtual_size_excludes_raw_padding_from_rva_mapping() {
        let mut data = build_pe_with_tls_callback(0);
        const SECTION_HEADER: usize = 0x188;
        const OPTIONAL_HEADER: usize = 0x98;
        const TLS_DIRECTORY: usize = OPTIONAL_HEADER + 112 + 9 * 8;
        data[SECTION_HEADER + 8..SECTION_HEADER + 12].copy_from_slice(&0x100u32.to_le_bytes());
        data[TLS_DIRECTORY..TLS_DIRECTORY + 8].fill(0);

        let info = ImageInfo::parse(&data).expect("section header is valid");
        assert_eq!(info.rva_to_file_offset(0x10ff), Some(0x2ff));
        assert_eq!(info.rva_to_file_offset(0x1100), None);
    }

    #[test]
    fn zero_virtual_size_uses_raw_extent_for_image_bounds() {
        let mut data = build_pe_with_tls_callback(0);
        const SECTION_HEADER: usize = 0x188;
        const OPTIONAL_HEADER: usize = 0x98;
        const TLS_DIRECTORY: usize = OPTIONAL_HEADER + 112 + 9 * 8;

        data[SECTION_HEADER + 8..SECTION_HEADER + 12].copy_from_slice(&0u32.to_le_bytes());
        data[SECTION_HEADER + 12..SECTION_HEADER + 16].copy_from_slice(&0x1fffu32.to_le_bytes());
        data[TLS_DIRECTORY..TLS_DIRECTORY + 8].fill(0);

        let err = ImageInfo::parse(&data)
            .expect_err("raw extent beyond SizeOfImage must be rejected when VirtualSize is zero");
        assert!(
            matches!(err, PeError::Malformed(_)),
            "expected Malformed, got {err:?}"
        );
    }

    /// A section with VirtualSize 0 is mapped over its SizeOfRawData, as
    /// `rva_to_file_offset` maps it; its TLS directory and callback array are
    /// found there too.
    #[test]
    fn zero_virtual_size_section_holds_the_tls_directory() {
        let mut data = build_pe_with_tls_callback(IMAGE_BASE + 0x1200);
        const SECTION_HEADER: usize = 0x188;
        data[SECTION_HEADER + 8..SECTION_HEADER + 12].copy_from_slice(&0u32.to_le_bytes());

        let info = ImageInfo::parse(&data).expect("a zero VirtualSize section maps its raw data");
        assert_eq!(info.rva_to_file_offset(0x1000), Some(0x200));
        let tls = info.tls.expect("TLS directory present");
        assert_eq!(tls.directory_rva, 0x1000);
        assert_eq!(tls.callback_rvas, vec![0x1200]);
    }

    #[test]
    fn section_rva_extent_overflow_is_rejected() {
        let mut data = build_pe_with_tls_callback(0);
        const SECTION_HEADER: usize = 0x188;
        const OPTIONAL_HEADER: usize = 0x98;
        const TLS_DIRECTORY: usize = OPTIONAL_HEADER + 112 + 9 * 8;

        data[SECTION_HEADER + 8..SECTION_HEADER + 12].copy_from_slice(&0x20u32.to_le_bytes());
        data[SECTION_HEADER + 12..SECTION_HEADER + 16]
            .copy_from_slice(&(u32::MAX - 0x0fu32).to_le_bytes());
        data[TLS_DIRECTORY..TLS_DIRECTORY + 8].fill(0);

        let err =
            ImageInfo::parse(&data).expect_err("section RVA addition overflow must be rejected");
        assert!(
            matches!(err, PeError::Malformed(_)),
            "expected Malformed, got {err:?}"
        );
    }

    /// Builds a minimal PE32+ with one named export `f` whose address table
    /// slot is `target_rva`. The export directory (RVA `0x1000`, file
    /// `0x200`) holds the name and ordinal tables, and `SizeOfImage` is
    /// `0x2000`.
    fn build_pe_with_export(target_rva: u32) -> Vec<u8> {
        let mut data = vec![0u8; 0x400];
        data[0] = b'M';
        data[1] = b'Z';
        data[0x3C..0x40].copy_from_slice(&0x80u32.to_le_bytes()); // e_lfanew

        data[0x80..0x84].copy_from_slice(b"PE\0\0");
        // File header at 0x84.
        data[0x84..0x86].copy_from_slice(&MACHINE_AMD64.to_le_bytes());
        data[0x86..0x88].copy_from_slice(&1u16.to_le_bytes()); // NumberOfSections
        data[0x94..0x96].copy_from_slice(&240u16.to_le_bytes()); // SizeOfOptionalHeader

        // Optional header at 0x98.
        let opt = 0x98;
        data[opt..opt + 2].copy_from_slice(&0x20Bu16.to_le_bytes()); // Magic (PE32+)
        data[opt + 16..opt + 20].copy_from_slice(&0x1000u32.to_le_bytes()); // entry point
        data[opt + 24..opt + 32].copy_from_slice(&IMAGE_BASE.to_le_bytes());
        data[opt + 32..opt + 36].copy_from_slice(&0x1000u32.to_le_bytes()); // SectionAlignment
        data[opt + 36..opt + 40].copy_from_slice(&0x200u32.to_le_bytes()); // FileAlignment
        data[opt + 56..opt + 60].copy_from_slice(&SIZE_OF_IMAGE.to_le_bytes());
        data[opt + 60..opt + 64].copy_from_slice(&0x200u32.to_le_bytes()); // SizeOfHeaders
        data[opt + 68..opt + 70].copy_from_slice(&3u16.to_le_bytes()); // Subsystem (CUI)
        data[opt + 108..opt + 112].copy_from_slice(&16u32.to_le_bytes()); // NumberOfRvaAndSizes
        // Export data directory (index 0): RVA 0x1000, 0x40 bytes.
        let export_dir = opt + 112;
        data[export_dir..export_dir + 4].copy_from_slice(&0x1000u32.to_le_bytes());
        data[export_dir + 4..export_dir + 8].copy_from_slice(&0x40u32.to_le_bytes());

        // Section header at 0x188: one ".edata" section, RVA 0x1000, file 0x200.
        let sh = 0x188;
        data[sh..sh + 6].copy_from_slice(b".edata");
        data[sh + 8..sh + 12].copy_from_slice(&0x1000u32.to_le_bytes()); // VirtualSize
        data[sh + 12..sh + 16].copy_from_slice(&0x1000u32.to_le_bytes()); // VirtualAddress
        data[sh + 16..sh + 20].copy_from_slice(&0x200u32.to_le_bytes()); // SizeOfRawData
        data[sh + 20..sh + 24].copy_from_slice(&0x200u32.to_le_bytes()); // PointerToRawData

        // Export directory at file offset 0x200 (RVA 0x1000).
        let ed = 0x200;
        data[ed + 12..ed + 16].copy_from_slice(&0x1028u32.to_le_bytes()); // Name
        data[ed + 16..ed + 20].copy_from_slice(&1u32.to_le_bytes()); // Base
        data[ed + 20..ed + 24].copy_from_slice(&1u32.to_le_bytes()); // NumberOfFunctions
        data[ed + 24..ed + 28].copy_from_slice(&1u32.to_le_bytes()); // NumberOfNames
        data[ed + 28..ed + 32].copy_from_slice(&0x1030u32.to_le_bytes()); // AddressOfFunctions
        data[ed + 32..ed + 36].copy_from_slice(&0x1034u32.to_le_bytes()); // AddressOfNames
        data[ed + 36..ed + 40].copy_from_slice(&0x1038u32.to_le_bytes()); // AddressOfNameOrdinals

        data[0x228..0x22A].copy_from_slice(b"f\0"); // export name at RVA 0x1028
        data[0x230..0x234].copy_from_slice(&target_rva.to_le_bytes());
        data[0x234..0x238].copy_from_slice(&0x1028u32.to_le_bytes());
        data[0x238..0x23A].copy_from_slice(&0u16.to_le_bytes());
        data
    }

    #[test]
    fn export_address_at_size_of_image_is_rejected() {
        let data = build_pe_with_export(SIZE_OF_IMAGE);
        let err =
            ImageInfo::parse(&data).expect_err("an export address at SizeOfImage must be rejected");
        assert!(
            matches!(err, PeError::Malformed(_)),
            "expected Malformed, got {err:?}"
        );
    }

    #[test]
    fn export_address_past_size_of_image_is_rejected() {
        let data = build_pe_with_export(SIZE_OF_IMAGE + 1);
        let err = ImageInfo::parse(&data)
            .expect_err("an export address past SizeOfImage must be rejected");
        assert!(
            matches!(err, PeError::Malformed(_)),
            "expected Malformed, got {err:?}"
        );
    }

    #[test]
    fn export_address_inside_image_parses() {
        let data = build_pe_with_export(0x1100);
        let info = ImageInfo::parse(&data).expect("an in-image export address must parse");
        assert_eq!(info.exports.len(), 1);
        assert_eq!(info.exports[0].name.as_deref(), Some("f"));
        assert_eq!(info.exports[0].rva, Some(0x1100));
        assert!(info.exports[0].forward.is_none());
    }
    #[test]
    fn section_raw_range_past_eof_is_rejected() {
        let mut data = build_pe_with_tls_callback(IMAGE_BASE + 0x1200);
        const SECTION_HEADER: usize = 0x188;
        // PointerToRawData 0x200 with SizeOfRawData 0x201 ends at 0x401,
        // one byte past the 0x400-byte buffer. The virtual extent is in
        // bounds, so only the raw range check can reject this.
        data[SECTION_HEADER + 16..SECTION_HEADER + 20].copy_from_slice(&0x201u32.to_le_bytes());

        let err =
            ImageInfo::parse(&data).expect_err("section raw range beyond EOF must be rejected");
        assert!(
            matches!(err, PeError::Malformed(ref m) if m.contains("raw range")),
            "expected the raw range bound to fire, got {err:?}"
        );
    }

    #[test]
    fn section_raw_range_ending_at_eof_parses() {
        // The builder's section is PointerToRawData 0x200 + SizeOfRawData
        // 0x200, exactly the 0x400-byte buffer.
        let data = build_pe_with_tls_callback(IMAGE_BASE + 0x1200);
        let info = ImageInfo::parse(&data).expect("raw range ending at EOF must parse");
        let section = &info.sections[0];
        assert_eq!(
            u64::from(section.file_offset) + u64::from(section.file_size),
            data.len() as u64
        );
    }

    #[test]
    fn zero_size_section_raw_pointer_past_eof_parses() {
        // An empty raw range is read by nobody, and linkers may leave
        // PointerToRawData meaningless when SizeOfRawData is 0, so the raw
        // bound only applies to sections that back bytes.
        let mut data = build_pe_with_tls_callback(0);
        const SECTION_HEADER: usize = 0x188;
        const OPTIONAL_HEADER: usize = 0x98;
        const TLS_DIRECTORY: usize = OPTIONAL_HEADER + 112 + 9 * 8;

        data[SECTION_HEADER + 16..SECTION_HEADER + 20].copy_from_slice(&0u32.to_le_bytes());
        data[SECTION_HEADER + 20..SECTION_HEADER + 24]
            .copy_from_slice(&0xffff_fff0u32.to_le_bytes());
        data[TLS_DIRECTORY..TLS_DIRECTORY + 8].fill(0);

        let info = ImageInfo::parse(&data).expect("zero-size section must parse");
        assert_eq!(info.sections[0].file_size, 0);
    }

    #[test]
    fn export_directory_ending_at_size_of_image_parses() {
        // Directory at RVA 0x1800 with size 0x800 ends exactly at
        // SizeOfImage 0x2000, tables included after the directory struct.
        let data = build_pe_with_export_directory(0x1800, 0x800);
        let info =
            ImageInfo::parse(&data).expect("export directory ending at SizeOfImage must parse");
        assert_eq!(info.exports.len(), 1);
        assert_eq!(info.exports[0].name.as_deref(), Some("Func"));
        assert_eq!(info.exports[0].rva, Some(0x1200));
        assert_eq!(info.exports[0].forward, None);

        // The same builder with an ordinary in-image directory also parses.
        let data = build_pe_with_export_directory(0x1000, 0x100);
        let info = ImageInfo::parse(&data).expect("in-image export directory must parse");
        assert_eq!(info.exports[0].name.as_deref(), Some("Func"));
    }

    #[test]
    fn tls_callback_array_past_limit_is_rejected() {
        const SECTION_HEADER: usize = 0x188;
        const OPTIONAL_HEADER: usize = 0x98;
        // A callback array of `valid` slots followed by `next` in the
        // following slot, backed by a section and image large enough to
        // hold 1025 slots at RVA 0x1100.
        let make = |valid: usize, next: u64| {
            let mut data = build_pe_with_tls_callback(0);
            let array_at = 0x300usize;
            let end = array_at + (valid + 1) * 8;
            data.resize(end, 0);
            let section_size = (end - 0x200) as u32;
            data[OPTIONAL_HEADER + 56..OPTIONAL_HEADER + 60]
                .copy_from_slice(&0x4000u32.to_le_bytes()); // SizeOfImage
            data[SECTION_HEADER + 8..SECTION_HEADER + 12]
                .copy_from_slice(&section_size.to_le_bytes()); // VirtualSize
            data[SECTION_HEADER + 16..SECTION_HEADER + 20]
                .copy_from_slice(&section_size.to_le_bytes()); // SizeOfRawData
            for i in 0..valid {
                let at = array_at + i * 8;
                data[at..at + 8].copy_from_slice(&(IMAGE_BASE + 0x1200).to_le_bytes());
            }
            let at = array_at + valid * 8;
            data[at..at + 8].copy_from_slice(&next.to_le_bytes());
            data
        };

        // Exactly MAX_TLS_CALLBACKS callbacks plus a null terminator parses.
        let info = ImageInfo::parse(&make(MAX_TLS_CALLBACKS, 0))
            .expect("callback array at the limit must parse");
        assert_eq!(
            info.tls.expect("TLS present").callback_rvas.len(),
            MAX_TLS_CALLBACKS
        );

        // A nonzero slot past the limit must not be silently dropped.
        let err = ImageInfo::parse(&make(MAX_TLS_CALLBACKS, IMAGE_BASE + 0x1200))
            .expect_err("callback array past the limit must be rejected");
        assert!(
            matches!(err, PeError::Malformed(ref m) if m.contains("more than 1024 callbacks")),
            "expected the TLS limit bound to fire, got {err:?}"
        );
    }

    #[test]
    fn entry_rva_inside_image_parses() {
        // A nonzero entry RVA strictly inside the image is accepted.
        let info = ImageInfo::parse(&minimal_image(0x2000, 0x1200)).expect("valid image");
        assert_eq!(info.entry_rva, 0x1200);
        assert_eq!(info.size_of_image, 0x2000);

        // An entry RVA of 0 means "no entry point" (the loader clears it) and
        // must stay accepted.
        let info = ImageInfo::parse(&minimal_image(0x2000, 0x0)).expect("cleared entry point");
        assert_eq!(info.entry_rva, 0);
    }

    /// Parses a `minimal_image` whose only fault is `entry_rva`, and returns the
    /// malformed-image message. SizeOfImage stays 0x2000 so the `.text` section
    /// [0x1000, 0x2000) is valid: only the entry-point check can reject it.
    fn entry_rva_error(entry_rva: u32) -> String {
        match ImageInfo::parse(&minimal_image(0x2000, entry_rva)) {
            Err(PeError::Malformed(msg)) => msg,
            other => panic!("entry RVA {entry_rva:#x}: expected Malformed, got {other:?}"),
        }
    }

    #[test]
    fn entry_rva_last_byte_of_image_parses() {
        // 0x1FFF is the last mapped byte of a 0x2000 image.
        let info = ImageInfo::parse(&minimal_image(0x2000, 0x1fff)).expect("entry inside image");
        assert_eq!(info.entry_rva, 0x1fff);
    }

    #[test]
    fn entry_rva_equal_to_size_of_image_is_rejected() {
        let msg = entry_rva_error(0x2000);
        assert!(msg.contains("entry point RVA 0x2000"), "{msg}");
        assert!(msg.contains("SizeOfImage 0x2000"), "{msg}");
    }

    #[test]
    fn entry_rva_past_size_of_image_is_rejected() {
        let msg = entry_rva_error(0x2001);
        assert!(msg.contains("entry point RVA 0x2001"), "{msg}");
        assert!(msg.contains("SizeOfImage 0x2000"), "{msg}");
    }
}

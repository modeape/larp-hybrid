//! Raw byte offsets of PE32+ header fields, for code that patches images.
//!
//! All offsets are relative to the start of the structure named in the
//! constant's prefix. They follow the published PE/COFF specification.

/// Offset of `e_lfanew` (u32) in the DOS header.
pub const DOS_E_LFANEW: usize = 0x3C;

/// Size of the `PE\0\0` signature that precedes the file header.
pub const NT_SIGNATURE_SIZE: usize = 4;
/// Size of `IMAGE_FILE_HEADER`.
pub const FILE_HEADER_SIZE: usize = 20;

/// `IMAGE_FILE_HEADER::SizeOfOptionalHeader` (u16).
pub const FILE_HEADER_SIZE_OF_OPTIONAL_HEADER: usize = 16;
/// `IMAGE_FILE_HEADER::Characteristics` (u16).
pub const FILE_HEADER_CHARACTERISTICS: usize = 18;

/// `IMAGE_OPTIONAL_HEADER64::AddressOfEntryPoint` (u32).
pub const OPT_ADDRESS_OF_ENTRY_POINT: usize = 16;
/// `IMAGE_OPTIONAL_HEADER64::CheckSum` (u32).
pub const OPT_CHECKSUM: usize = 64;
/// `IMAGE_OPTIONAL_HEADER64::DllCharacteristics` (u16).
pub const OPT_DLL_CHARACTERISTICS: usize = 70;
/// `IMAGE_OPTIONAL_HEADER64::NumberOfRvaAndSizes` (u32).
pub const OPT_NUMBER_OF_RVA_AND_SIZES: usize = 108;
/// First `IMAGE_DATA_DIRECTORY` entry (each is `{ rva: u32, size: u32 }`).
pub const OPT_DATA_DIRECTORY: usize = 112;
/// Size of one `IMAGE_DATA_DIRECTORY`.
pub const DATA_DIRECTORY_SIZE: usize = 8;

/// `IMAGE_TLS_DIRECTORY64::AddressOfCallBacks` (u64 VA).
pub const TLS64_ADDRESS_OF_CALLBACKS: usize = 24;

/// Data directory indices.
pub mod dir {
    pub const IMPORT: usize = 1;
    pub const EXCEPTION: usize = 3;
    pub const BASERELOC: usize = 5;
    pub const LOAD_CONFIG: usize = 10;
    pub const BOUND_IMPORT: usize = 11;
    pub const IAT: usize = 12;
}

/// `IMAGE_FILE_HEADER::Characteristics` flags.
pub mod file_flags {
    pub const RELOCS_STRIPPED: u16 = 0x0001;
    pub const DLL: u16 = 0x2000;
}

/// `IMAGE_OPTIONAL_HEADER64::DllCharacteristics` flags.
pub mod dll_flags {
    pub const HIGH_ENTROPY_VA: u16 = 0x0020;
    pub const DYNAMIC_BASE: u16 = 0x0040;
    pub const FORCE_INTEGRITY: u16 = 0x0080;
    pub const NX_COMPAT: u16 = 0x0100;
    pub const APPCONTAINER: u16 = 0x1000;
    pub const GUARD_CF: u16 = 0x4000;
}

/// `IMAGE_OPTIONAL_HEADER64::Subsystem` values.
pub mod subsystem {
    pub const WINDOWS_GUI: u16 = 2;
    pub const WINDOWS_CUI: u16 = 3;
    pub const XBOX: u16 = 14;
    pub const XBOX_CODE_CATALOG: u16 = 17;
}

/// Offset of the optional header from the start of the file.
pub fn optional_header_offset(data: &[u8]) -> Option<usize> {
    let file = file_header_offset(data)?;
    let size = read_u16(data, file.checked_add(FILE_HEADER_SIZE_OF_OPTIONAL_HEADER)?)? as usize;
    let optional = file.checked_add(FILE_HEADER_SIZE)?;
    data.get(optional..optional.checked_add(size)?)?;
    Some(optional)
}

/// Offset of the file header from the start of the file.
pub fn file_header_offset(data: &[u8]) -> Option<usize> {
    let lfanew = read_u32(data, DOS_E_LFANEW)? as usize;
    if read_u32(data, lfanew)? != u32::from_le_bytes(*b"PE\0\0") {
        return None;
    }
    let file = lfanew.checked_add(NT_SIGNATURE_SIZE)?;
    data.get(lfanew..file.checked_add(FILE_HEADER_SIZE)?)?;
    Some(file)
}

/// Offset of data directory `index` from the start of the file.
pub fn data_directory_offset(data: &[u8], index: usize) -> Option<usize> {
    let file = file_header_offset(data)?;
    let size_of_opt =
        read_u16(data, file.checked_add(FILE_HEADER_SIZE_OF_OPTIONAL_HEADER)?)? as usize;
    let opt = optional_header_offset(data)?;
    let count = read_u32(data, opt.checked_add(OPT_NUMBER_OF_RVA_AND_SIZES)?)? as usize;
    if index >= count {
        return None;
    }
    let rel = OPT_DATA_DIRECTORY.checked_add(index.checked_mul(DATA_DIRECTORY_SIZE)?)?;
    if rel.checked_add(DATA_DIRECTORY_SIZE)? > size_of_opt {
        return None;
    }
    let at = opt.checked_add(rel)?;
    if at.checked_add(DATA_DIRECTORY_SIZE)? > data.len() {
        return None;
    }
    Some(at)
}

pub fn read_u16(data: &[u8], at: usize) -> Option<u16> {
    let end = at.checked_add(2)?;
    Some(u16::from_le_bytes(data.get(at..end)?.try_into().ok()?))
}

pub fn read_u32(data: &[u8], at: usize) -> Option<u32> {
    let end = at.checked_add(4)?;
    Some(u32::from_le_bytes(data.get(at..end)?.try_into().ok()?))
}

pub fn read_u64(data: &[u8], at: usize) -> Option<u64> {
    let end = at.checked_add(8)?;
    Some(u64::from_le_bytes(data.get(at..end)?.try_into().ok()?))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn minimal_pe_header(size_of_opt: u16, num_rva_and_sizes: u32, total_len: usize) -> Vec<u8> {
        let mut buf = vec![0u8; total_len];
        let lfanew: u32 = 0x40;
        buf[DOS_E_LFANEW..DOS_E_LFANEW + 4].copy_from_slice(&lfanew.to_le_bytes());
        buf[lfanew as usize..lfanew as usize + NT_SIGNATURE_SIZE].copy_from_slice(b"PE\0\0");
        let file = lfanew as usize + NT_SIGNATURE_SIZE;
        buf[file + 16..file + 18].copy_from_slice(&size_of_opt.to_le_bytes());
        let opt = file + FILE_HEADER_SIZE;
        buf[opt + OPT_NUMBER_OF_RVA_AND_SIZES..opt + OPT_NUMBER_OF_RVA_AND_SIZES + 4]
            .copy_from_slice(&num_rva_and_sizes.to_le_bytes());
        buf
    }

    #[test]
    fn returns_valid_in_bounds_data_directory_offset() {
        let size_of_opt = (OPT_DATA_DIRECTORY + 16 * DATA_DIRECTORY_SIZE) as u16;
        let opt = 0x40 + NT_SIGNATURE_SIZE + FILE_HEADER_SIZE;
        let buf = minimal_pe_header(size_of_opt, 16, opt + size_of_opt as usize);
        assert_eq!(
            data_directory_offset(&buf, dir::BOUND_IMPORT),
            Some(opt + OPT_DATA_DIRECTORY + dir::BOUND_IMPORT * DATA_DIRECTORY_SIZE)
        );
    }

    #[test]
    fn rejects_directory_past_size_of_optional_header() {
        // Only 6 data directories fit inside SizeOfOptionalHeader (112 + 6*8 = 160),
        // even though NumberOfRvaAndSizes claims 16 and the buffer is larger (section table follows).
        let size_of_opt = (OPT_DATA_DIRECTORY + 6 * DATA_DIRECTORY_SIZE) as u16;
        let buf = minimal_pe_header(size_of_opt, 16, 0x200);
        assert!(data_directory_offset(&buf, dir::BASERELOC).is_some());
        assert_eq!(data_directory_offset(&buf, dir::BOUND_IMPORT), None);
    }

    #[test]
    fn rejects_directory_past_end_of_buffer() {
        // Buffer ends immediately after NumberOfRvaAndSizes (0x40 + 4 + 20 + 112 = 0xC8).
        let size_of_opt = (OPT_DATA_DIRECTORY + 16 * DATA_DIRECTORY_SIZE) as u16;
        let buf = minimal_pe_header(size_of_opt, 16, 0xC8);
        assert_eq!(data_directory_offset(&buf, dir::IMPORT), None);
        assert_eq!(data_directory_offset(&buf, dir::BOUND_IMPORT), None);
    }

    #[test]
    fn rejects_read_offsets_that_overflow_usize() {
        assert_eq!(read_u16(&[], usize::MAX), None);
        assert_eq!(read_u32(&[], usize::MAX), None);
        assert_eq!(read_u64(&[], usize::MAX), None);
    }

    #[test]
    fn rejects_missing_or_truncated_nt_headers() {
        let mut buf = vec![0u8; DOS_E_LFANEW + 4];
        buf[DOS_E_LFANEW..DOS_E_LFANEW + 4].copy_from_slice(&0x40u32.to_le_bytes());
        assert_eq!(file_header_offset(&buf), None);
        assert_eq!(optional_header_offset(&buf), None);

        let mut buf = vec![0u8; 0x40 + NT_SIGNATURE_SIZE + FILE_HEADER_SIZE];
        buf[DOS_E_LFANEW..DOS_E_LFANEW + 4].copy_from_slice(&0x40u32.to_le_bytes());
        buf[0x40..0x44].copy_from_slice(b"NOPE");
        assert_eq!(file_header_offset(&buf), None);
        assert_eq!(optional_header_offset(&buf), None);
    }

    #[test]
    fn rejects_an_optional_header_truncated_by_the_file_end() {
        let size_of_opt = (OPT_DATA_DIRECTORY + DATA_DIRECTORY_SIZE) as u16;
        let opt = 0x40 + NT_SIGNATURE_SIZE + FILE_HEADER_SIZE;
        let buf = minimal_pe_header(size_of_opt, 1, opt + size_of_opt as usize - 1);
        assert_eq!(optional_header_offset(&buf), None);
    }
}

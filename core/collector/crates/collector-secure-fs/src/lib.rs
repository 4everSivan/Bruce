#![deny(unsafe_code)]

//! Unix 私有目录 / 文件权限收紧 (C269)。
//!
//! usage-history、request-log 与缓存条目此前各自复制一份 0700 / 0600 设置;
//! 这里保留唯一实现, 非 unix 平台为 no-op。

#[cfg(unix)]
use std::fs;
use std::fs::File;
use std::io;
use std::path::Path;

/// 目录收紧到 0700 (仅当前用户可读写执行)。
pub fn restrict_directory(path: &Path) {
    restrict(path, 0o700);
}

/// 单个文件收紧到 0600。
pub fn restrict_file(path: &Path) {
    restrict(path, 0o600);
}

/// 已打开的临时文件收紧到 0600 (写入前调用, rename 后权限随文件保留)。
#[cfg(unix)]
pub fn restrict_open_file(file: &File) -> io::Result<()> {
    use std::os::unix::fs::PermissionsExt;
    file.set_permissions(fs::Permissions::from_mode(0o600))
}

#[cfg(not(unix))]
pub fn restrict_open_file(_file: &File) -> io::Result<()> {
    Ok(())
}

/// SQLite 台账及其 WAL / SHM 附属文件收紧到 0600; 不存在的文件静默跳过。
pub fn restrict_database_files(path: &Path) {
    let mut candidates = Vec::with_capacity(3);
    candidates.push(path.to_path_buf());
    if let Some(name) = path.file_name().and_then(|name| name.to_str()) {
        candidates.push(path.with_file_name(format!("{name}-wal")));
        candidates.push(path.with_file_name(format!("{name}-shm")));
    }
    for candidate in candidates {
        restrict_file(&candidate);
    }
}

#[cfg(unix)]
fn restrict(path: &Path, mode: u32) {
    use std::os::unix::fs::PermissionsExt;
    let _ = fs::set_permissions(path, fs::Permissions::from_mode(mode));
}

#[cfg(not(unix))]
fn restrict(_path: &Path, _mode: u32) {}

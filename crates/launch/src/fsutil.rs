use std::fs;
use std::io;
use std::os::unix::fs::{MetadataExt, PermissionsExt};
use std::path::{Component, Path, PathBuf};

pub fn exists(path: &Path) -> bool {
    fs::symlink_metadata(path).is_ok()
}

pub fn remove_any(path: &Path) -> io::Result<()> {
    match fs::symlink_metadata(path) {
        Ok(meta) if meta.is_dir() => fs::remove_dir_all(path),
        Ok(_) => fs::remove_file(path),
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(()),
        Err(e) => Err(e),
    }
}

fn parent(path: &Path) -> &Path {
    path.parent().unwrap_or(Path::new("/"))
}

// the layer is served beneath the game's writes, so every copy is owned by the user and writable
pub fn copy_tree(src: &Path, dst: &Path, mode: Option<u32>) -> io::Result<()> {
    copy_root(Path::new("/nix/store"), src, dst, mode)
}

fn copy_root(store: &Path, src: &Path, dst: &Path, mode: Option<u32>) -> io::Result<()> {
    if src.is_symlink() {
        return copy_from(store, &[], src, dst, mode);
    }
    let root = fs::canonicalize(src)?;
    copy_from(store, &[root.clone()], &root, dst, mode)
}

// whether following the link by its own path never leaves the tree, so the copy has its target too
fn stays_inside(src: &Path, link: &Path, tree: &Path) -> bool {
    let Ok(dir) = parent(src).strip_prefix(tree) else {
        return false;
    };
    let mut depth = dir.components().count();
    link.components().all(|part| match part {
        Component::Normal(_) => {
            depth += 1;
            true
        }
        Component::ParentDir if depth > 0 => {
            depth -= 1;
            true
        }
        Component::CurDir => true,
        _ => false,
    })
}

// trail holds the tree being copied and, before it, the trees whose links led there
fn copy_from(
    store: &Path,
    trail: &[PathBuf],
    src: &Path,
    dst: &Path,
    mode: Option<u32>,
) -> io::Result<()> {
    let meta = fs::symlink_metadata(src)?;
    if meta.file_type().is_symlink() {
        let link = fs::read_link(src)?;
        let copied = trail
            .last()
            .is_some_and(|tree| stays_inside(src, &link, tree));
        // nobody can write a file in the store, so a link there is followed, unless that never ends
        match fs::canonicalize(src) {
            Ok(real)
                if !copied
                    && real.starts_with(store)
                    && !trail.iter().any(|tree| tree.starts_with(&real)) =>
            {
                let trail = [trail, &[real.clone()]].concat();
                copy_from(store, &trail, &real, dst, mode)?
            }
            _ => std::os::unix::fs::symlink(link, dst)?,
        }
    } else if meta.is_dir() {
        fs::create_dir(dst)?;
        fs::set_permissions(dst, fs::Permissions::from_mode(0o755))?;
        for entry in fs::read_dir(src)? {
            let entry = entry?;
            copy_from(
                store,
                trail,
                &entry.path(),
                &dst.join(entry.file_name()),
                mode,
            )?;
        }
    } else {
        fs::copy(src, dst)?;
        let mode = mode.unwrap_or(if meta.mode() & 0o111 != 0 {
            0o755
        } else {
            0o644
        });
        fs::set_permissions(dst, fs::Permissions::from_mode(mode))?;
    }
    Ok(())
}

pub fn walk(dir: &Path, f: &mut dyn FnMut(&Path, &fs::Metadata)) -> io::Result<()> {
    for entry in fs::read_dir(dir)? {
        let entry = entry?;
        let path = entry.path();
        let meta = fs::symlink_metadata(&path)?;
        if meta.is_dir() {
            walk(&path, f)?;
        }
        f(&path, &meta);
    }
    Ok(())
}

pub fn relative<'a>(path: &'a Path, base: &Path) -> &'a str {
    path.strip_prefix(base)
        .ok()
        .and_then(|p| p.to_str())
        .unwrap_or("")
}

pub fn ancestors(target: &str) -> impl Iterator<Item = &str> {
    target.match_indices('/').map(move |(i, _)| &target[..i])
}

// a symlinked file is edited where it points, so the link stays
pub fn resolve(path: &Path) -> PathBuf {
    let mut path = path.to_path_buf();
    for _ in 0..40 {
        let Ok(link) = fs::read_link(&path) else {
            break;
        };
        path = parent(&path).join(link);
    }
    path
}

// the pid keeps two launches that share a prefix off each other's temp file
pub fn write_atomic(path: &Path, bytes: &[u8], mode_of: &Path) -> io::Result<()> {
    let dir = path.parent().unwrap_or(Path::new("."));
    let name = path
        .file_name()
        .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidInput, "path has no file name"))?;
    let tmp = dir.join(format!(
        ".{}.{}.scn-tmp",
        name.to_string_lossy(),
        std::process::id()
    ));
    let _ = fs::remove_file(&tmp);
    if let Err(e) = write_through(&tmp, path, bytes, mode_of) {
        let _ = fs::remove_file(&tmp);
        return Err(e);
    }
    // the file is in place by now, so a directory that cannot be synced is no failure
    let _ = fs::File::open(dir).and_then(|d| d.sync_all());
    Ok(())
}

fn write_through(tmp: &Path, path: &Path, bytes: &[u8], mode_of: &Path) -> io::Result<()> {
    let mut file = fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(tmp)?;
    if let Ok(meta) = fs::metadata(mode_of) {
        file.set_permissions(meta.permissions())?;
    }
    io::Write::write_all(&mut file, bytes)?;
    file.sync_all()?;
    drop(file);
    fs::rename(tmp, path)
}

#[cfg(test)]
mod tests {
    use super::{copy_root, write_atomic};
    use std::fs;
    use std::os::unix::fs::PermissionsExt;

    #[test]
    fn writes_and_keeps_the_mode() {
        let dir = std::env::temp_dir().join(format!("scn-launch-fsutil-{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        let path = dir.join("Engine.ini");
        fs::write(&path, b"old").unwrap();
        fs::set_permissions(&path, fs::Permissions::from_mode(0o600)).unwrap();
        write_atomic(&path, b"new", &path).unwrap();
        assert_eq!(fs::read(&path).unwrap(), b"new");
        assert_eq!(
            fs::metadata(&path).unwrap().permissions().mode() & 0o777,
            0o600
        );
        let copy = dir.join("original.ini");
        write_atomic(&copy, b"old", &path).unwrap();
        assert_eq!(
            fs::metadata(&copy).unwrap().permissions().mode() & 0o777,
            0o600
        );
        fs::remove_file(&copy).unwrap();
        let left: Vec<_> = fs::read_dir(&dir)
            .unwrap()
            .flatten()
            .map(|e| e.file_name())
            .collect();
        assert_eq!(left, vec![std::ffi::OsString::from("Engine.ini")]);
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn a_failed_write_leaves_no_temp_file() {
        let dir =
            std::env::temp_dir().join(format!("scn-launch-fsutil-fail-{}", std::process::id()));
        let target = dir.join("target");
        fs::create_dir_all(target.join("inner")).unwrap();
        assert!(write_atomic(&target, b"x", &target).is_err());
        assert_eq!(fs::read_dir(&dir).unwrap().count(), 1);
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn a_directory_that_cannot_be_synced_is_no_failure() {
        let dir =
            std::env::temp_dir().join(format!("scn-launch-fsutil-sync-{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        let path = dir.join("f.ini");
        fs::set_permissions(&dir, fs::Permissions::from_mode(0o300)).unwrap();
        let written = write_atomic(&path, b"x", &path);
        fs::set_permissions(&dir, fs::Permissions::from_mode(0o700)).unwrap();
        written.unwrap();
        assert_eq!(fs::read(&path).unwrap(), b"x");
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn links_into_the_store_are_copied_as_files() {
        let dir = std::env::temp_dir().join(format!("scn-launch-copy-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        let store = dir.join("store");
        let tree = store.join("tree");
        fs::create_dir_all(dir.join("home")).unwrap();
        fs::create_dir_all(store.join("config")).unwrap();
        fs::create_dir_all(&tree).unwrap();
        fs::write(store.join("config/b.cfg"), b"x").unwrap();
        fs::set_permissions(
            store.join("config/b.cfg"),
            fs::Permissions::from_mode(0o444),
        )
        .unwrap();
        let link = |to: &std::path::Path, at: &str| {
            std::os::unix::fs::symlink(to, tree.join(at)).unwrap();
        };
        link(&store.join("config"), "config");
        link(&store.join("config/b.cfg"), "b.cfg");
        link("b.cfg".as_ref(), "alias.cfg");
        link(&store.join("missing"), "dangling");
        link(&dir.join("home"), "outside");
        link(&tree, "loop");
        fs::create_dir_all(store.join("lib")).unwrap();
        std::os::unix::fs::symlink("../config/b.cfg", store.join("lib/out.cfg")).unwrap();
        std::os::unix::fs::symlink(store.join("lib"), store.join("config/lib")).unwrap();
        std::os::unix::fs::symlink(store.join("config"), store.join("lib/config")).unwrap();
        link(&store.join("lib"), "lib");
        fs::write(store.join("lib/real.cfg"), b"x").unwrap();
        std::os::unix::fs::symlink("../lib/real.cfg", store.join("lib/named.cfg")).unwrap();
        link(&store.join("lib"), "plugins");
        let out = dir.join("out");
        copy_root(&store, &tree, &out, None).unwrap();
        for name in [
            "b.cfg",
            "config/b.cfg",
            "lib/out.cfg",
            "lib/named.cfg",
            "plugins/named.cfg",
        ] {
            let meta = fs::symlink_metadata(out.join(name)).unwrap();
            assert!(meta.is_file(), "{name}");
            assert_eq!(meta.permissions().mode() & 0o777, 0o644);
        }
        for name in ["alias.cfg", "dangling", "outside", "loop"] {
            assert!(out.join(name).is_symlink(), "{name}");
        }
        copy_root(&store, &tree.join("b.cfg"), &dir.join("alone.cfg"), None).unwrap();
        assert!(!dir.join("alone.cfg").is_symlink());
        fs::remove_dir_all(&dir).unwrap();
    }
}

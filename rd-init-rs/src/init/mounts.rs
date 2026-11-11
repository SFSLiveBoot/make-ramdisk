//! Mount helpers: tmpfs, source and overlay root mounts.

use anyhow::{Context, Result};
use std::fs;
use std::io::Read;
use std::path::Path;

use super::Config;

impl Config {
    fn mount_tmpfs(&self, target: &str) -> Result<()> {
        nix::mount::mount(
            Some("tmpfs"),
            target,
            Some("tmpfs"),
            nix::mount::MsFlags::empty(),
            Some("mode=0755"),
        )
        .with_context(|| format!("mounting tmpfs on {}", target))
    }

    fn mount_source(&self, source: &str, target: &str, read_only: bool) -> Result<()> {
        let fs: &str = if source == "mem" { "tmpfs" } else { &self.fs_type(source)? };
        let flags = if read_only { nix::mount::MsFlags::MS_RDONLY } else { nix::mount::MsFlags::empty() };
        nix::mount::mount(Some(source), target, Some(fs), flags, None::<&str>)
            .with_context(|| format!("mounting {} on {}", source, target))
    }

    /// Mount point for a content part backed by an SFS layer: the `.sfs` suffix is replaced
    /// with the layer's last modified timestamp, read as a 32-bit little-endian integer at
    /// offset 8 of the SFS file, e.g. `00-root.sfs` mounts at `/.parts/00-root.1794424981`.
    fn sfs_mount_point(&self, file: &str) -> Result<String> {
        let file_name = file.rsplit('/').next().unwrap().to_string();
        let stem = file_name.strip_suffix(".sfs").unwrap_or(&file_name).to_string();
        let mut f = fs::File::open(file).with_context(|| format!("opening {} for SFS timestamp", file))?;
        let mut header = [0u8; 12];
        f.read_exact(&mut header).with_context(|| format!("reading SFS timestamp from {}", file))?;
        let timestamp = u32::from_le_bytes([header[8], header[9], header[10], header[11]]);
        Ok(format!("/.parts/{}.{}", stem, timestamp))
    }

    pub(crate) fn mount_root(&mut self, root: &str) -> Result<()> {
        fs::create_dir_all("/realroot")?;
        fs::create_dir_all("/live")?;

        let parts: Vec<String> = root
            .split('+')
            .map(|p| p.trim().to_string())
            .filter(|p| !p.is_empty())
            .collect();

        // The source for loop-mounted content is mounted read-only, except when the topmost
        // layer is a writable loop-mounted filesystem image (e.g. ext4) for persistent storage
        // instead of a memory-backed `mem` layer, which is the only case that needs RW.
        let last_part = parts.last().map(|p| p.trim().to_string()).unwrap_or_default();
        let last_part_is_rw_image = last_part.contains(':')
            && {
                let idx = last_part.find(':').unwrap();
                let after = last_part[idx + 1..].trim();
                !after.ends_with(".sfs")
            };

        // If the rootfs is prefixed with `mem:`, then `/live` should be tmpfs and all sfs component files should be copied there before loop-mounting to /.parts.
        let copy_up = root.starts_with("mem:");
        let mut live = "/live".to_string();
        let mut live_mounted = false;
        let mut live_mounts: Vec<String> = Vec::new();
        let mut mounted: Vec<(String, String)> = Vec::new();
        let mut content_mounts: Vec<String> = Vec::new();
        let mut storage_mount: Option<String> = None;

        for part in parts {
            let part = part.trim().to_string();
            if part.is_empty() {
                continue;
            }

            if part.contains(':') {
                let idx = part.find(':').unwrap();
                let before = part[..idx].trim().to_string();
                let after = part[idx + 1..].trim().to_string();

                let source_read_only = !(before == "mem" || last_part_is_rw_image);
                let source_mnt = if before.is_empty() {
                    live.clone()
                } else {
                    let source_mnt = if live_mounted {
                        format!("/live{}", live_mounts.len())
                    } else {
                        "/live".to_string()
                    };
                    live_mounted = true;
                    live_mounts.push(source_mnt.clone());
                    self.mount_source(&before, &source_mnt, source_read_only)?;
                    source_mnt
                };
                live = source_mnt.clone();

                let pattern = format!(
                    "{}/{}",
                    source_mnt.trim_end_matches('/'),
                    after.trim_start_matches('/')
                );
                let mut files: Vec<String> = Vec::new();
                if copy_up {
                    // The rootfs is prefixed with `mem:`, so the component files should be copied into the tmpfs-backed /live before mounting.
                    for entry in glob::glob(&pattern)? {
                        let entry = entry?;
                        let file_name = entry.file_name().unwrap().to_string_lossy().into_owned();
                        let dst = format!("{}/{}", source_mnt.trim_end_matches('/'), file_name);
                        fs::copy(&entry, &dst)?;
                        files.push(dst);
                    }
                } else if after.contains('*') || after.contains('[') {
                    // The component may be designated by a glob pattern (e.g. `*.sfs`), all matching files form stacked content layers.
                    for entry in glob::glob(&pattern)? {
                        let entry = entry?;
                        files.push(entry.to_string_lossy().into_owned());
                    }
                } else {
                    files.push(pattern.clone());
                }
                if files.is_empty() {
                    anyhow::bail!("no files found matching pattern {}", pattern);
                }

                for file in files {
                    let file_name = file.rsplit('/').next().unwrap().to_string();
                    let target = if file.ends_with(".sfs") {
                        self.sfs_mount_point(&file)?
                    } else {
                        format!("/.parts/{}", file_name)
                    };
                    if let Some(parent) = Path::new(&target).parent() {
                        fs::create_dir_all(parent)?;
                    }
                    fs::create_dir_all(&target)?;
                    let fstype = if file.ends_with(".sfs") {
                        "squashfs".to_string()
                    } else {
                        self.fs_type(&file)?
                    };
                    let loop_read_only = !(part == last_part && last_part_is_rw_image);
                    self.mount_loop(&file, &target, &fstype, loop_read_only)?;
                    content_mounts.push(target.clone());
                    storage_mount = Some(if loop_read_only { source_mnt.clone() } else { target.clone() });
                    mounted.push((part.clone(), target));
                }
            } else {
                let target = if part.ends_with(".sfs") {
                    self.sfs_mount_point(&part)?
                } else {
                    format!("/.parts/{}", part)
                };
                fs::create_dir_all(&target)?;
                if part == "mem" {
                    self.mount_tmpfs(&target)?;
                    storage_mount = Some(target.clone());
                } else if part.ends_with(".sfs") {
                    self.mount_loop(&part, &target, "squashfs", true)?;
                    content_mounts.push(target.clone());
                } else {
                    self.mount_source(&part, &target, false)?;
                    storage_mount = Some(target.clone());
                }
                mounted.push((part.clone(), target));
            }
        }

        // Finally mount them all together as overlayfs on /realroot, with all content parts stacked as lower layers, the last mounted part on top of the earlier ones.
        let lower = if content_mounts.is_empty() {
            mounted.last().map(|m| m.1.clone()).unwrap_or_default()
        } else {
            content_mounts
                .iter()
                .rev()
                .map(|s| s.as_str())
                .collect::<Vec<&str>>()
                .join(":")
        };
        fs::create_dir_all("/realroot/.parts")?;
        let (upper, work) = if let Some(storage) = storage_mount.clone() {
            (
                format!("{}/upper", storage),
                format!("{}/work", storage),
            )
        } else if !lower.is_empty() {
            (
                format!("{}/upper", lower),
                format!("{}/work", lower),
            )
        } else {
            (
                "/realroot/.parts".to_string(),
                "/realroot/.parts/.work".to_string(),
            )
        };
        fs::create_dir_all(&upper)?;
        fs::create_dir_all(&work)?;
        let data = format!("lowerdir={},upperdir={},workdir={}", lower, upper, work);
        let data_str: &str = &data;
        nix::mount::mount(
            Some("overlay"),
            "/realroot",
            Some("overlay"),
            nix::mount::MsFlags::empty(),
            Some(data_str),
        )
        .with_context(|| format!("mounting overlay root on /realroot with lowerdir {}", lower))?;

        // After mounting as overlay, create /realroot/.parts and move each individual part from /.parts/XXX to /realroot/.parts/XXX.
        for (_, target) in mounted {
            let dst = format!("/realroot{}", target);
            fs::create_dir_all(&dst)?;
            nix::mount::mount(
                Some(target.as_str()),
                dst.as_str(),
                None::<&str>,
                nix::mount::MsFlags::MS_MOVE,
                None::<&str>,
            )?;
        }
        for mnt in live_mounts {
            let dst = format!("/realroot{}", mnt);
            fs::create_dir_all(&dst)?;
            nix::mount::mount(
                Some(mnt.as_str()),
                dst.as_str(),
                None::<&str>,
                nix::mount::MsFlags::MS_MOVE,
                None::<&str>,
            )?;
        }

        self.root_mounted = true;
        Ok(())
    }
}

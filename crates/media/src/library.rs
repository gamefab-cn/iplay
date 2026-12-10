use serde::{Deserialize, Serialize};
use std::{
    fs,
    io::{Read, Write},
    path::{Path, PathBuf},
};
use tempfile::NamedTempFile;

const LIMIT: u64 = 512 * 1024;

#[derive(Default, Deserialize, Serialize)]
#[serde(default)]
pub(crate) struct Library {
    pub files: Vec<PathBuf>,
    pub active: Option<PathBuf>,
    pub position: f64,
}

impl Library {
    pub fn read(path: &Path) -> Self {
        let mut bytes = Vec::new();
        if fs::File::open(path)
            .and_then(|file| file.take(LIMIT + 1).read_to_end(&mut bytes))
            .is_err()
            || bytes.len() as u64 > LIMIT
        {
            return Self::default();
        }
        serde_json::from_slice(&bytes).unwrap_or_default()
    }

    pub fn write(&self, path: &Path) -> Result<(), String> {
        let bytes = serde_json::to_vec(self).map_err(|error| error.to_string())?;
        if bytes.len() as u64 > LIMIT {
            return Err("播放记录超过存储限制".into());
        }
        let parent = path.parent().ok_or("播放记录路径无效")?;
        fs::create_dir_all(parent).map_err(|error| error.to_string())?;
        let mut temporary = NamedTempFile::new_in(parent).map_err(|error| error.to_string())?;
        temporary
            .write_all(&bytes)
            .map_err(|error| error.to_string())?;
        temporary
            .as_file()
            .sync_all()
            .map_err(|error| error.to_string())?;
        temporary.persist(path).map_err(|error| error.to_string())?;
        Ok(())
    }
}

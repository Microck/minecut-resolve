use std::io::Read;
use std::process::{Child, ChildStderr, Command, Stdio};
use std::thread::{self, JoinHandle};

pub fn spawn_streamed(command: &mut Command) -> Result<Child, String> {
    command
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|error| format!("could not run {:?}: {error}", command.get_program()))
}

/// Drain stderr concurrently so a full pipe cannot block ffmpeg. Only a bounded
/// tail is retained for diagnostics.
pub fn drain_stderr(stderr: ChildStderr) -> JoinHandle<Vec<u8>> {
    thread::spawn(move || {
        let mut stderr = stderr;
        let mut tail = Vec::new();
        let mut buffer = [0_u8; 8192];
        loop {
            match stderr.read(&mut buffer) {
                Ok(0) => break,
                Ok(count) => {
                    tail.extend_from_slice(&buffer[..count]);
                    if tail.len() > 65_536 {
                        let excess = tail.len() - 65_536;
                        tail.drain(..excess);
                    }
                }
                Err(_) => break,
            }
        }
        tail
    })
}

pub fn stderr_text(bytes: &[u8]) -> String {
    String::from_utf8_lossy(bytes).trim().to_string()
}

/// BufferedReader.read(n) in Python fills the requested amount unless EOF.
/// Reproduce that behavior rather than relying on a potentially short OS read.
pub fn read_up_to(reader: &mut impl Read, length: usize) -> std::io::Result<Vec<u8>> {
    let mut result = vec![0_u8; length];
    let mut filled = 0;
    while filled < length {
        match reader.read(&mut result[filled..]) {
            Ok(0) => break,
            Ok(count) => filled += count,
            Err(error) if error.kind() == std::io::ErrorKind::Interrupted => continue,
            Err(error) => return Err(error),
        }
    }
    result.truncate(filled);
    Ok(result)
}

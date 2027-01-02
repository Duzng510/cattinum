//! The bus: bytes in, whole NDJSON frames out, and the reply each frame earns.

use std::io;

use crate::dispatch::{self, Status};
use crate::protocol::{self, Frame, Rejection, MAX_FRAME_BYTES};

/// One inbound frame, already cut at its newline.
#[derive(Debug, Clone, PartialEq)]
pub enum Inbound {
    Line(String),
    Refused(Rejection),
}

/// Splits a byte stream into frames for one connection, keeping the partial tail until the rest of
/// the line arrives.
#[derive(Debug, Default)]
pub struct Framer {
    buffer: Vec<u8>,
}

impl Framer {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn push(&mut self, chunk: &[u8]) -> Vec<Inbound> {
        self.buffer.extend_from_slice(chunk);
        let mut frames = Vec::new();
        while let Some(newline) = self.buffer.iter().position(|byte| *byte == b'\n') {
            let line = self.buffer[..newline].to_vec();
            self.buffer.drain(..=newline);
            frames.push(classify(line));
        }
        // A run of bytes with no newline at all still has to stop growing.
        if self.buffer.len() > MAX_FRAME_BYTES {
            frames.push(Inbound::Refused(refuse(protocol::Reject::FrameTooLong)));
            self.buffer.clear();
        }
        frames
    }
}

fn classify(line: Vec<u8>) -> Inbound {
    if line.len() > MAX_FRAME_BYTES {
        return Inbound::Refused(refuse(protocol::Reject::FrameTooLong));
    }
    match std::str::from_utf8(&line) {
        Ok(text) => Inbound::Line(text.to_owned()),
        Err(_) => Inbound::Refused(refuse(protocol::Reject::ParseError)),
    }
}

fn refuse(reason: protocol::Reject) -> Rejection {
    Rejection { id: None, reason }
}

/// Answers every frame of one read with the bytes to write back.
///
/// An `Err` here means the daemon could not encode its own reply; the caller drops that peer rather
/// than guessing at a frame.
pub fn answer(frames: Vec<Inbound>, status: &Status<'_>) -> io::Result<Vec<u8>> {
    let mut out = Vec::new();
    for frame in frames {
        write_reply(&mut out, frame, status)?;
    }
    Ok(out)
}

/// The request and its answer share one scope: the reply echoes the request's own `id`.
fn write_reply(out: &mut Vec<u8>, frame: Inbound, status: &Status<'_>) -> io::Result<()> {
    match frame {
        Inbound::Line(text) => {
            let parsed = protocol::parse(&text);
            let reply = match &parsed {
                Ok(request) => dispatch::handle(request, status),
                Err(reject) => protocol::reject(reject.id.as_ref(), reject.reason),
            };
            emit(out, &reply)
        }
        Inbound::Refused(reject) => {
            let reply = protocol::reject(reject.id.as_ref(), reject.reason);
            emit(out, &reply)
        }
    }
}

fn emit(out: &mut Vec<u8>, reply: &Frame<'_>) -> io::Result<()> {
    out.extend_from_slice(reply.line()?.as_bytes());
    Ok(())
}

# RTG blitter register ABI

This document defines the core-side interface used by the Minimig RTG
driver. The interface is versioned and independently probed; an old core
with no blitter returns zero from the capability registers.

All register addresses below are word offsets from the RTG register base
(`$B80100` on legacy cores, or board base plus `$800100` on Zorro III
cores). Addresses and sizes are VRAM byte offsets; the 8 MiB RTG aperture
starts at VRAM offset zero.

## Discovery

| Offset | Width | Name | Meaning |
| --- | ---: | --- | --- |
| `$10` | 16 | `BLT_CAPS` | Operation capability bits |
| `$12` | 16 | `BLT_VERSION` | Register ABI version; currently `$0100` |
| `$14` | 16 | `BLT_STATUS` | Completion state and active error |
| `$16` | 16 | `BLT_MAX_WIDTH` | Largest byte/template row accepted |
| `$18` | 16 | `BLT_MAX_HEIGHT` | Largest row count accepted |

`BLT_CAPS` bits:

| Bit | Meaning |
| ---: | --- |
| 0 | Byte fill |
| 1 | Byte copy |
| 2 | Solid line |
| 3 | 1-bit template expansion |
| 4 | Planar-to-chunky/direct conversion |
| 5 | Abort support |
| 6 | Coherent with CPU cache/write queue |
| 7 | Unaligned byte addresses |

Capability bits are operational requirements, not a declaration of the
underlying implementation. PrismRTG must decline an operation unless its
corresponding bit is set.

`BLT_STATUS`:

| Bits | Meaning |
| ---: | --- |
| 0 | Busy |
| 1 | Done, sticky until the next command |
| 3:2 | Reserved |
| 7:4 | Error code |
| 11:8 | Accepted command |

Error codes are `0` none, `1` range/size, `2` unsupported flags, `3` DDR
timeout, and `4` aborted.

## Command descriptor

The descriptor registers are writable only. A command takes a snapshot when
`BLT_COMMAND` is written. A start is ignored while busy.

| Offset | Width | Name | Meaning |
| --- | ---: | --- | --- |
| `$1A` | 16 | `BLT_COMMAND` | Opcode; writing while busy does not start a second job |
| `$1C` | 16 | `BLT_FLAGS` | Operation flags |
| `$20` | 32 | `BLT_SRC` | Source VRAM byte offset |
| `$24` | 32 | `BLT_DST` | Destination VRAM byte offset |
| `$28` | 16 | `BLT_SSTRIDE` | Source bytes per row |
| `$2A` | 16 | `BLT_DSTRIDE` | Destination bytes per row |
| `$2C` | 16 | `BLT_WIDTH` | Byte width, pixel width, or command-specific width |
| `$2E` | 16 | `BLT_HEIGHT` | Rows/pixels |
| `$30` | 32 | `BLT_ARG0` | Foreground/pattern/colour |
| `$34` | 32 | `BLT_ARG1` | Background or secondary colour |
| `$38` | 32 | `BLT_AUX0` | Operation-specific argument |
| `$3C` | 32 | `BLT_AUX1` | Operation-specific argument |

Opcodes:

| Value | Name | Operation |
| ---: | --- | --- |
| `$0` | Abort | Request an orderly abort; no effect when idle |
| `$1` | Fill | Repeat a 32-bit byte pattern across a byte rectangle |
| `$2` | Copy | Copy a byte rectangle through the row buffer |
| `$3` | Line | Draw one solid line |
| `$4` | Template | Expand packed 1-bit source rows |
| `$5` | Planar | Convert packed planar source rows to chunky pixels |

Common flags:

| Bits | Meaning |
| ---: | --- |
| 1:0 | Bytes per pixel: `0=1`, `1=2`, `2=3`, `3=4` |
| 2 | Reverse row order |
| 3 | Transparent background/source |
| 7:4 | Operation-specific, documented below |

## Fill

- `DST`, `DSTRIDE`, `WIDTH` and `HEIGHT` describe a byte rectangle.
- `ARG0` is a repeating four-byte pattern. Byte zero is bits 31:24, byte one
  is bits 23:16, and so on.
- `SRC`, `SSTRIDE`, `ARG1`, `AUX0` and `AUX1` are ignored.

## Copy

- `SRC` and `DST` point to the beginning source and destination rows.
- `WIDTH` is bytes per row. `SSTRIDE` and `DSTRIDE` are byte strides.
- A complete source row is read before its destination is written, so a
  same-row overlap is safe.
- For vertical overlap the driver chooses forward or reverse row order and
  sets flag bit 2 for reverse traversal. It must pre-position `SRC` and `DST`
  at the final rows.
- Different surfaces whose memory ranges overlap are a driver-side error and
  must fall back to the CPU.

## Line

- `DST` is the first pixel byte; `DSTRIDE` is the destination row pitch.
- `AUX0[15:0]` and `AUX1[15:0]` are signed X and Y deltas to the final pixel.
- `ARG0` is the pixel bytes in VRAM order.
- `FLAGS[1:0]` selects bytes per pixel. The line uses PrismRTG's
  rounded Bresenham rule.

## Template

- `SRC` points to packed 1-bit rows, most-significant bit first.
- `SSTRIDE` is the source bytes per row.
- `DST` and `DSTRIDE` describe the destination pixels.
- `WIDTH` is pixels, `HEIGHT` is rows, and `ARG0`/`ARG1` are foreground and
  background pixel bytes.
- Flag bit 3 means transparent: zero template bits leave destination bytes
  unchanged. Otherwise zero bits use `ARG1`.
- Template source size is bounded by the row-buffer/staging limit.

## Planar

- `SRC` points to the packed plane tile. Plane `n` starts at
  `SRC + n * SSTRIDE * HEIGHT`.
- `SSTRIDE` is the packed source bytes per row, `WIDTH` is pixels and
  `HEIGHT` is rows.
- `AUX0` points to an optional 256-entry, 4-byte palette in VRAM byte order.
- `AUX1[7:0]` is the valid-plane mask and `AUX1[15:8]` is the plane count.
- A 1-byte-per-pixel destination can omit the palette. Other depths require
  it.
- The initial implementation supports only the source-copy minterm with a full
  plane mask. Other minterms/partial masks are declined by the driver.
- Planar tiles are limited to 8192 pixels wide. This keeps all eight packed
  planes, including unaligned-row slack, inside the shared 16 KiB row buffer.

## Coherence and completion

The driver writes descriptors last, then writes `BLT_COMMAND`. Before a
descriptor starts, the core waits for all queued CPU writes. `BLT_STATUS.busy`
clears only after the last DDR write has been accepted and CPU-side cache/read
streams have been invalidated. After busy clears, CPU reads may use the normal
DDR path without an explicit cache instruction.

Abort is edge/request based: the driver writes command `$0`, then keeps
polling status until busy clears. A reset or abort never leaves a partial DDR
burst in flight, although already-written destination words remain modified.

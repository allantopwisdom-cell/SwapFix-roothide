#!/usr/bin/env node
// 生成 Prefs bundle 图标（纯色圆角方块 PNG，29/58/87px 三倍率）。
'use strict';
const fs = require('fs');
const path = require('path');
const zlib = require('zlib');

function crc32(buf) {
  let c, crc = 0xFFFFFFFF;
  for (let i = 0; i < buf.length; i++) {
    c = (crc ^ buf[i]) & 0xFF;
    for (let k = 0; k < 8; k++) c = c & 1 ? 0xEDB88320 ^ (c >>> 1) : c >>> 1;
    crc = (crc >>> 8) ^ c;
  }
  return (crc ^ 0xFFFFFFFF) >>> 0;
}

function chunk(type, data) {
  const len = Buffer.alloc(4);
  len.writeUInt32BE(data.length);
  const typeBuf = Buffer.from(type, 'ascii');
  const crc = Buffer.alloc(4);
  crc.writeUInt32BE(crc32(Buffer.concat([typeBuf, data])));
  return Buffer.concat([len, typeBuf, data, crc]);
}

function makePng(size) {
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(size, 0);
  ihdr.writeUInt32BE(size, 4);
  ihdr[8] = 8;   // bit depth
  ihdr[9] = 6;   // RGBA
  const raw = Buffer.alloc(size * (1 + size * 4));
  const r = size * 0.22 | 0;
  const fg = [0x4A, 0x90, 0xD9, 0xFF];   // 蓝
  const bg = [0xFF, 0xFF, 0xFF, 0x00];   // 透明
  for (let y = 0; y < size; y++) {
    const rowOff = y * (1 + size * 4);
    raw[rowOff] = 0; // filter none
    for (let x = 0; x < size; x++) {
      const dx = Math.min(x, size - 1 - x), dy = Math.min(y, size - 1 - y);
      const corner = Math.max(r - dx, r - dy);
      const inside = corner * corner <= r * r - Math.max(0, corner) || (dx >= r || dy >= r);
      const c = inside ? fg : bg;
      const o = rowOff + 1 + x * 4;
      raw[o] = c[0]; raw[o + 1] = c[1]; raw[o + 2] = c[2]; raw[o + 3] = c[3];
    }
  }
  return Buffer.concat([
    Buffer.from([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
    chunk('IHDR', ihdr),
    chunk('IDAT', zlib.deflateSync(raw, { level: 9 })),
    chunk('IEND', Buffer.alloc(0)),
  ]);
}

const outDir = path.join(__dirname, '..', 'Prefs', 'Resources');
fs.mkdirSync(outDir, { recursive: true });
fs.writeFileSync(path.join(outDir, 'icon.png'), makePng(29));
fs.writeFileSync(path.join(outDir, 'icon@2x.png'), makePng(58));
fs.writeFileSync(path.join(outDir, 'icon@3x.png'), makePng(87));
console.log('icons written to', outDir);

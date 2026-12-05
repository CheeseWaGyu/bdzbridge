import assert from 'node:assert/strict'
import { test } from 'node:test'
import { fmtBytes, fmtMB } from '../src/api.js'

// The recorder's MB are a million bytes, and its own screen writes them over 1000: a recording of 772 MB is 0.8 GB
// there, where over 1024 it was 0.7 GB.
test('a recording\'s size is written over 1000, as the recorder writes it', () => {
  assert.equal(fmtMB(772), '0.8 GB')
  assert.equal(fmtMB(45_200), '45.2 GB')
  assert.equal(fmtMB(0), '0.0 GB')
})

test('a disk\'s bytes are written in powers of ten', () => {
  assert.equal(fmtBytes(4_000_000_000_000), '4.00 TB')
  assert.equal(fmtBytes(8_556_380_160), '8.6 GB')
})

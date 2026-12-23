'use strict';

const assert = require('node:assert/strict');
const path = require('node:path');

const realNode = process.execPath;
const preload = path.join(__dirname, '..', 'lib', 'node-execpath-fix.cjs');
const linker = '/apex/com.android.runtime/bin/linker64';

function setExecPath(value) {
  Object.defineProperty(process, 'execPath', {
    configurable: true,
    enumerable: true,
    value,
    writable: true,
  });
}

// Simulate Termux: Node reports the dynamic linker instead of itself.
setExecPath(linker);
process.env.HERMES_NODE = realNode;
require(preload);
assert.equal(process.execPath, realNode, 'preload should restore HERMES_NODE as process.execPath');

// Without the launcher's HERMES_NODE the preload must not alter Node.
delete process.env.HERMES_NODE;
delete require.cache[require.resolve(preload)];
setExecPath(linker);
require(preload);
assert.equal(process.execPath, linker, 'preload should leave Node untouched without HERMES_NODE');

console.log('Node execPath preload tests passed.');

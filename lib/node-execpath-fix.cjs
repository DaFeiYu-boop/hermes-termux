'use strict';

// Hermes' bundled Android Node can report the dynamic linker as
// process.execPath instead of the Node executable. Hermes Webapp's build
// scripts spawn Node through process.execPath, which then fails with
// "bad ELF magic". The Hermes launcher already exports the real path in
// HERMES_NODE; use it when the two disagree.
const actual = process.env.HERMES_NODE;
if (actual && process.execPath !== actual) {
  try {
    Object.defineProperty(process, 'execPath', {
      configurable: true,
      enumerable: true,
      value: actual,
      writable: true,
    });
  } catch (error) {
    process.stderr.write(
      `hermes-termux: could not patch Node execPath: ${error && error.message ? error.message : error}\n`,
    );
  }
}

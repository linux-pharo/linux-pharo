// SPDX-License-Identifier: GPL-2.0-only
// The calls of checks/kernel-lib, timed on the WebAssembly build: what the same bitcode costs when every value
// is an untagged integer in a register. Run it under node with V8's flags to choose the compiler:
//   node --liftoff-only --wasm-enforce-bounds-checks time.mjs all.wasm drivers.cases all.expected
//     (the one-pass compiler, with a compare before every access to memory)
//   node --no-liftoff time.mjs …   (the optimizing compiler)
// Prints one line per driver, "us <name> <best microseconds for its calls of one pass>", and "us total <sum>".
// Twelve passes; the first is left out. The time includes the call from JavaScript into WebAssembly.
import { readFileSync } from 'node:fs';
const [wasmPath, casesPath, expectedPath] = process.argv.slice(2);
const types = new Map();
for (const line of readFileSync(casesPath, 'utf8').split('\n')) {
	const words = line.replace(/#.*/, '').trim().split(/\s+/);
	if (words.length > 1) types.set(words[0], words.slice(1, words.indexOf('->')));
}
const module = await WebAssembly.compile(readFileSync(wasmPath));
const imports = {};
for (const { module: from, name, kind } of WebAssembly.Module.imports(module)) {
	imports[from] ??= {};
	if (kind === 'function') imports[from][name] = () => { throw new Error(`call to ${name}`); };
}
const { exports } = await WebAssembly.instantiate(module, imports);
const calls = new Map();
for (const line of readFileSync(expectedPath, 'utf8').split('\n')) {
	const words = line.trim().split(/\s+/);
	if (words.length < 2) continue;
	const kinds = types.get(words[0]);
	const args = words.slice(1, -1).map((word, i) => (kinds[i] === 'i32' ? Number(BigInt.asIntN(32, BigInt(word))) : BigInt.asIntN(64, BigInt(word))));
	if (!calls.has(words[0])) calls.set(words[0], []);
	calls.get(words[0]).push(args);
}
const best = new Map();
for (let pass = 0; pass < 12; pass++) {
	for (const [name, list] of calls) {
		const fn = exports[name];
		const start = process.hrtime.bigint();
		for (const args of list) { try { fn(...args); } catch (error) { } }
		const us = Number(process.hrtime.bigint() - start) / 1000;
		if (pass > 0) best.set(name, Math.min(best.get(name) ?? Infinity, us));
	}
}
let total = 0;
for (const [name, us] of best) { total += us; console.log(`us ${name} ${us.toFixed(0)}`); }
console.log(`us total ${total.toFixed(0)}`);

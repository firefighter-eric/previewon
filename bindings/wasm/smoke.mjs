// No JS dependencies. Check the compiled module's import boundary and run a
// real edit trace with Rust-owned, aligned scratch storage.
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const path = new URL("../../target/wasm32-unknown-unknown/debug/previewon_ffi.wasm", import.meta.url);
const { instance, module } = await WebAssembly.instantiate(await readFile(path), {});
assert.deepEqual(WebAssembly.Module.imports(module), []);
const api = instance.exports;
assert.equal(api.po_abi_version(), 1);
const trace = await readFile(new URL("../../tests/contracts/page-edits.tsv", import.meta.url), "utf8");
const actions = { move: 1, remove: 2, duplicate: 3, left: 4, right: 5, undo: 7, redo: 8 };
const base = api.po_scratch_new();
const view = () => new DataView(api.memory.buffer);
let handle = 0;
try {
    view().setBigUint64(base, 1n, true);
    view().setUint32(base + 8, 4, true);
    assert.equal(api.po_create(base, 1, 0, base + 16), 0);
    handle = view().getUint32(base + 16, true);
    assert.ok(handle);
    let steps = 0;
    for (const line of trace.trim().split(/\r?\n/)) {
        if (line.startsWith("#")) continue;
        const [name, at, to, focus, revision, ids, turns] = line.split("\t");
        assert.ok(Object.hasOwn(actions, name), line);
        assert.equal(api.po_edit(handle, actions[name], Number(at), Number(to)), Number(focus), line);
        assert.equal(api.po_state(handle, base), 0);
        assert.equal(view().getBigUint64(base, true), BigInt(revision), line);
        const count = view().getUint32(base + 8, true);
        assert.ok(count <= 4);
        assert.equal(api.po_copy_pages(handle, base, 4), 0);
        const records = Array.from({ length: count }, (_, i) => base + i * 64);
        assert.equal(records.map(p => view().getBigUint64(p, true)).join(","), ids, line);
        assert.equal(records.map(p => view().getUint32(p + 20, true)).join(","), turns, line);
        steps++;
    }
    console.log("Wasm passed the portable trace with", steps, "edits and zero host imports.");
} finally {
    api.po_destroy(handle);
    api.po_scratch_free(base);
}

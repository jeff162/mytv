import assert from "node:assert/strict";
import test from "node:test";
import {
  PORTABLE_SHORTCUT,
  repairPortableShortcut,
  type ShortcutFiles,
} from "../../electron/portableShortcut";

const folder = "C:\\Users\\Pat Example\\MyTV";
const exe = `${folder}\\mytv-bin\\MyTV.exe`;
const shortcut = `${folder}\\${PORTABLE_SHORTCUT}`;

// An in-memory folder of shortcuts, recording each write.
function shortcutFiles(existing: Record<string, string | null> = {}, writes = true) {
  const links = new Map(Object.entries(existing));
  const written: { file: string; target: string; replace: boolean }[] = [];
  const files: ShortcutFiles = {
    exists: (file) => links.has(file),
    read: (file) => links.get(file) ?? null,
    write: (file, target, replace) => {
      written.push({ file, target, replace });
      if (writes) links.set(file, target);
      return writes;
    },
  };
  return { files, written };
}

test("a missing shortcut is created for the zip's program", () => {
  const { files, written } = shortcutFiles();
  assert.deepEqual(repairPortableShortcut(exe, folder, files), {
    file: shortcut,
    result: "written",
  });
  assert.deepEqual(written, [{ file: shortcut, target: exe, replace: false }]);
});

test("a shortcut already naming this program is left alone, whatever the case of its path", () => {
  const { files, written } = shortcutFiles({ [shortcut]: exe.toUpperCase() });
  assert.deepEqual(repairPortableShortcut(exe, folder, files), {
    file: shortcut,
    result: "unchanged",
  });
  assert.deepEqual(written, []);
});

test("a shortcut naming another copy, or one that cannot be read, is replaced", () => {
  for (const target of ["D:\\Old MyTV\\mytv-bin\\MyTV.exe", null]) {
    const { files, written } = shortcutFiles({ [shortcut]: target });
    assert.equal(repairPortableShortcut(exe, folder, files)?.result, "written");
    assert.deepEqual(written, [{ file: shortcut, target: exe, replace: true }]);
  }
});

test("a failed write is reported", () => {
  const { files } = shortcutFiles({}, false);
  assert.equal(repairPortableShortcut(exe, folder, files)?.result, "failed");
});

test("only the zip's mytv-bin\\MyTV.exe writes a shortcut", () => {
  const { files, written } = shortcutFiles();
  // An installed app.
  assert.equal(repairPortableShortcut("C:\\Program Files\\MyTV\\MyTV.exe", null, files), null);
  // A MyTV.exe taken out of mytv-bin keeps its data beside itself, and is easy to find already.
  assert.equal(repairPortableShortcut(`${folder}\\MyTV.exe`, folder, files), null);
  // PORTABLE_EXECUTABLE_DIR naming a folder the program is not in.
  assert.equal(repairPortableShortcut(exe, "C:\\Temp\\check", files), null);
  assert.deepEqual(written, []);
});

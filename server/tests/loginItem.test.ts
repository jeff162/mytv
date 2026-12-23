import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";
import {
  LOGIN_ARGUMENT,
  loginItemState,
  macAgentPath,
  macAgentPlist,
  parseMacAgentPlist,
  parseRegQuery,
  repairLoginItem,
  setLoginItem,
  windowsRunCommand,
  windowsValueName,
} from "../../electron/loginItem";

test("the Windows Run value quotes the program and passes the login argument", () => {
  const exe = "C:\\Users\\Pat Example\\MyTV\\mytv-bin\\MyTV.exe";
  assert.equal(windowsRunCommand(exe), `"${exe}" ${LOGIN_ARGUMENT}`);
  assert.notEqual(windowsValueName(true), windowsValueName(false));
});

test("the program is read back from reg's output, and only for the value asked about", () => {
  const exe = "C:\\Users\\Pat Example\\MyTV\\mytv-bin\\MyTV.exe";
  const output = [
    "",
    "HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Run",
    `    MyTV (portable)    REG_SZ    ${windowsRunCommand(exe)}`,
    "",
  ].join("\r\n");
  assert.equal(parseRegQuery(output, "MyTV (portable)"), exe);
  // "MyTV" is the start of the other name, but not that value.
  assert.equal(parseRegQuery(output, "MyTV"), null);
  assert.equal(
    parseRegQuery("    MyTV    REG_SZ    C:\\MyTV\\MyTV.exe --x", "MyTV"),
    "C:\\MyTV\\MyTV.exe",
  );
  assert.equal(parseRegQuery("", "MyTV"), null);
});

test("the macOS LaunchAgent runs the program with the login argument, and reads back", () => {
  const exe = "/Applications/MyTV & Co.app/Contents/MacOS/MyTV";
  const plist = macAgentPlist(exe);
  assert.match(
    plist,
    /<string>\/Applications\/MyTV &amp; Co\.app\/Contents\/MacOS\/MyTV<\/string>/,
  );
  assert.match(plist, new RegExp(`<string>${LOGIN_ARGUMENT}</string>`));
  assert.match(plist, /<key>RunAtLoad<\/key>\s*<true\/>/);
  assert.equal(parseMacAgentPlist(plist), exe);
  assert.equal(parseMacAgentPlist("<plist></plist>"), null);
});

function macContext(home: string, execPath = "/Applications/MyTV.app/Contents/MacOS/MyTV") {
  return { platform: "darwin" as const, execPath, portable: false, home };
}

test("on macOS, turning it on writes the agent, and off removes it", () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-login-"));
  try {
    const context = macContext(home);
    assert.deepEqual(loginItemState(context), { available: true, on: false });
    assert.equal(setLoginItem(context, true), null);
    assert.ok(fs.existsSync(macAgentPath(home)));
    assert.deepEqual(loginItemState(context), { available: true, on: true });
    // Another copy sees that the entry is not its own.
    assert.equal(
      loginItemState(macContext(home, "/Users/pat/Desktop/MyTV.app/Contents/MacOS/MyTV")).on,
      false,
    );
    assert.equal(setLoginItem(context, false), null);
    assert.ok(!fs.existsSync(macAgentPath(home)));
    assert.equal(setLoginItem(context, false), null);
  } finally {
    fs.rmSync(home, { recursive: true, force: true });
  }
});

test("an entry for a program that is gone is pointed at this copy; one for a copy that exists is not", () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-login-"));
  try {
    const old = macContext(home, "/Users/pat/Downloads/MyTV.app/Contents/MacOS/MyTV");
    const moved = macContext(home);
    setLoginItem(old, true);
    assert.equal(
      repairLoginItem(moved, () => true),
      false,
    );
    assert.equal(loginItemState(moved).on, false);
    assert.equal(
      repairLoginItem(moved, () => false),
      true,
    );
    assert.equal(loginItemState(moved).on, true);
    // Nothing to repair once it names this copy, or when there is no entry.
    assert.equal(
      repairLoginItem(moved, () => false),
      false,
    );
    setLoginItem(moved, false);
    assert.equal(
      repairLoginItem(moved, () => false),
      false,
    );
  } finally {
    fs.rmSync(home, { recursive: true, force: true });
  }
});

test("a translocated Mac app and other platforms cannot turn it on", () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-login-"));
  try {
    const translocated = macContext(
      home,
      "/private/var/folders/xy/T/AppTranslocation/1234/d/MyTV.app/Contents/MacOS/MyTV",
    );
    const state = loginItemState(translocated);
    assert.equal(state.available, false);
    assert.match(state.reason ?? "", /Applications folder/);
    assert.equal(setLoginItem(translocated, true), state.reason);
    assert.ok(!fs.existsSync(macAgentPath(home)));
    const linux = { platform: "linux" as const, execPath: "/opt/MyTV/mytv", portable: false, home };
    assert.equal(loginItemState(linux).available, false);
  } finally {
    fs.rmSync(home, { recursive: true, force: true });
  }
});

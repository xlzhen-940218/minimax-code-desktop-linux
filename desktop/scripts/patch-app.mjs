// Applies the small Linux-only fixes the upstream desktop build does not need.
// Each patch is anchored on the shipped code and stays a no-op when the anchor
// no longer matches, so a new app release builds with a warning instead of
// failing.
import { existsSync, readFileSync, readdirSync, writeFileSync } from "node:fs";
import path from "node:path";

const appDirArg = process.argv.find((argument) => argument.startsWith("--app="));
const appDir = path.resolve(appDirArg ? appDirArg.slice("--app=".length) : "");

// The patched code carries this comment, so it doubles as the "already
// applied" check.
const LINUX_TRAY_MARKER = "Linux tray hosts (StatusNotifierItem) never deliver click or";

// The tray behaviour ships in two shapes.
//
// Until 3.1.16 the main process was a directory of modules and the tray code
// lived in dist/main/modules/tray/index.js. Since 3.1.27 the main process is a
// single bundle, the tray code is inlined into it, and the module file only
// remains as an unused leftover that nothing loads.
//
// A patch that only touches the leftover changes nothing at runtime, which is
// how the tray menu ended up empty on Linux. Both shapes are patched, and the
// result is verified against every file that carries the tray behaviour.
const TRAY_PATCHES = [
  {
    file: path.join(appDir, "dist/main/bundle/index.cjs"),
    description: "Linux tray context menu (bundled main process)",
    anchor: `  t.setContextMenu(null);
  t.on("click", () => {
    bringToFront();
  });
  t.on("right-click", () => {
    t.popUpContextMenu(createContextMenu());
  });
`,
    replacement: `  t.setContextMenu(null);
  t.on("click", () => {
    bringToFront();
  });
  t.on("right-click", () => {
    t.popUpContextMenu(createContextMenu());
  });
  if (process.platform === "linux") {
    // Linux tray hosts (StatusNotifierItem) never deliver click or
    // right-click events, so attach the menu up front instead.
    t.setContextMenu(createContextMenu());
  }
`,
  },
  {
    file: path.join(appDir, "dist/main/modules/tray/index.js"),
    description: "Linux tray context menu (tray module)",
    anchor: `    t.setContextMenu(null);
    t.on('click', () => {
        (0, window_1.bringToFront)();
    });
    t.on('right-click', () => {
        t.popUpContextMenu(createContextMenu());
    });
`,
    replacement: `    t.setContextMenu(null);
    t.on('click', () => {
        (0, window_1.bringToFront)();
    });
    t.on('right-click', () => {
        t.popUpContextMenu(createContextMenu());
    });
    if (process.platform === 'linux') {
        // Linux tray hosts (StatusNotifierItem) never deliver click or
        // right-click events, so attach the menu up front instead.
        t.setContextMenu(createContextMenu());
    }
`,
  },
];

function applyPatch({ file, description, anchor, replacement }) {
  if (!existsSync(file)) {
    console.warn(`[patch] skipped ${description}: ${file} not found`);
    return false;
  }
  const source = readFileSync(file, "utf8");
  if (source.includes(LINUX_TRAY_MARKER)) {
    console.log(`[patch] ${description} already applied`);
    return true;
  }
  if (!source.includes(anchor)) {
    console.warn(`[patch] skipped ${description}: anchor changed in this app release`);
    return false;
  }
  writeFileSync(file, source.replace(anchor, replacement));
  console.log(`[patch] applied ${description}`);
  return true;
}

function collectFiles(dir) {
  const files = [];
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) files.push(...collectFiles(full));
    else files.push(full);
  }
  return files;
}

// The tray menu is empty on Linux unless the file that carries the tray
// behaviour attaches it, so the build fails when one of the carriers is
// missing the menu instead of shipping a broken tray.
function verifyTrayMenu() {
  const mainDir = path.join(appDir, "dist/main");
  if (!existsSync(mainDir)) {
    console.warn("[patch] no dist/main directory: the Linux tray menu was not verified");
    return;
  }
  const carriers = collectFiles(mainDir).filter((file) => {
    try {
      return readFileSync(file, "utf8").includes("applyTrayBehavior");
    } catch {
      return false;
    }
  });
  if (carriers.length === 0) {
    console.warn("[patch] no tray behaviour found under dist/main: the Linux tray menu was not verified");
    return;
  }
  const broken = carriers.filter((file) => !readFileSync(file, "utf8").includes(LINUX_TRAY_MARKER));
  if (broken.length > 0) {
    console.error(
      "[patch] the Linux tray context menu is missing from: " +
        broken.map((file) => path.relative(appDir, file)).join(", "),
    );
    console.error("[patch] the tray menu would stay empty on Linux; update the anchors in this script");
    process.exitCode = 1;
  }
}

for (const patch of TRAY_PATCHES) {
  applyPatch(patch);
}

verifyTrayMenu();

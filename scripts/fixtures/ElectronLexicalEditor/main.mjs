import { app, BrowserWindow, Menu } from "electron";
import http from "node:http";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));

function parseArgs(argv) {
  const args = {
    readyFile: "",
    forceAxRenderer: false,
    forceAxElectron: false,
  };
  for (let i = 2; i < argv.length; i++) {
    const arg = argv[i];
    if (arg === "--ready-file" && i + 1 < argv.length) {
      args.readyFile = argv[++i];
    } else if (arg === "--force-ax-renderer") {
      args.forceAxRenderer = true;
    } else if (arg === "--force-ax-electron") {
      args.forceAxElectron = true;
    }
  }
  return args;
}

const args = parseArgs(process.argv);

if (args.forceAxRenderer) {
  app.commandLine.appendSwitch("force-renderer-accessibility");
}

let win = null;
let server = null;

function installMenu() {
  const template = [
    {
      label: app.name,
      submenu: [{ role: "quit" }],
    },
    {
      label: "Edit",
      submenu: [
        { role: "undo" },
        { role: "redo" },
        { type: "separator" },
        { role: "cut" },
        { role: "copy" },
        { role: "paste" },
        { role: "delete" },
        { role: "selectAll" },
      ],
    },
  ];
  Menu.setApplicationMenu(Menu.buildFromTemplate(template));
}

function readBody(req) {
  return new Promise((resolve, reject) => {
    let body = "";
    req.setEncoding("utf8");
    req.on("data", (chunk) => {
      body += chunk;
      if (body.length > 1_048_576) {
        reject(new Error("body too large"));
      }
    });
    req.on("end", () => {
      if (!body) {
        resolve({});
        return;
      }
      try {
        resolve(JSON.parse(body));
      } catch (err) {
        reject(err);
      }
    });
    req.on("error", reject);
  });
}

function sendJSON(res, status, payload) {
  const data = Buffer.from(JSON.stringify(payload));
  res.writeHead(status, {
    "Content-Type": "application/json",
    "Content-Length": data.length,
    Connection: "close",
  });
  res.end(data);
}

async function readFixtureState() {
  const state = await win.webContents.executeJavaScript(
    "window.__lexicalFixture && window.__lexicalFixture.getState()",
    true
  );
  return {
    ok: true,
    pid: process.pid,
    bundle_id: "com.github.Electron",
    mode: "editor",
    editor: "electron-lexical",
    electron_version: process.versions.electron,
    chrome_version: process.versions.chrome,
    force_ax_renderer: args.forceAxRenderer,
    force_ax_electron: args.forceAxElectron,
    accessibility_support_enabled: app.isAccessibilitySupportEnabled(),
    is_active: win.isFocused(),
    window_is_key: win.isFocused(),
    window_is_visible: win.isVisible(),
    focused_field: "a",
    fields: {
      a: {
        text: state?.text ?? "",
        selection: state?.selection ?? [0, 0],
      },
    },
    dom_inner_text: state?.dom_inner_text ?? "",
    dom_text_content: state?.dom_text_content ?? "",
    paragraphs: state?.paragraphs ?? [],
    links: state?.links ?? [],
    pills: state?.pills ?? [],
    lexical_json: state?.lexical_json ?? null,
    paste_count: state?.paste_count ?? 0,
    delete_count: state?.delete_count ?? 0,
    last_paste: state?.last_paste ?? "",
    paste_history: state?.paste_history ?? [],
    delete_events: state?.delete_events ?? [],
    input_events: state?.input_events ?? [],
  };
}

function startServer() {
  return new Promise((resolve, reject) => {
    server = http.createServer(async (req, res) => {
      try {
        const url = req.url || "/";
        if (req.method === "GET" && url === "/state") {
          sendJSON(res, 200, await readFixtureState());
          return;
        }
        if (req.method === "POST" && url === "/scenario") {
          const body = await readBody(req);
          const name = String(body.name || "plain_multi_paragraph");
          const select = body.select === "all" ? "all" : "end";
          await win.webContents.executeJavaScript(
            `window.__lexicalFixture.loadScenario(${JSON.stringify(name)}, ${JSON.stringify(select)})`,
            true
          );
          sendJSON(res, 200, await readFixtureState());
          return;
        }
        if (req.method === "POST" && url === "/select-all") {
          await win.webContents.executeJavaScript("window.__lexicalFixture.selectAll()", true);
          sendJSON(res, 200, await readFixtureState());
          return;
        }
        if (req.method === "POST" && url === "/set-caret-end") {
          await win.webContents.executeJavaScript("window.__lexicalFixture.setCaretEnd()", true);
          sendJSON(res, 200, await readFixtureState());
          return;
        }
        if (req.method === "POST" && url === "/focus") {
          win.show();
          win.focus();
          win.webContents.focus();
          await win.webContents.executeJavaScript("window.__lexicalFixture.focus()", true);
          sendJSON(res, 200, await readFixtureState());
          return;
        }
        if (req.method === "POST" && url === "/activate") {
          app.focus({ steal: true });
          win.show();
          win.focus();
          win.webContents.focus();
          await win.webContents.executeJavaScript("window.__lexicalFixture.focus()", true);
          sendJSON(res, 200, await readFixtureState());
          return;
        }
        sendJSON(res, 404, { ok: false, error: "unknown endpoint" });
      } catch (err) {
        sendJSON(res, 500, { ok: false, error: String(err && err.message ? err.message : err) });
      }
    });
    server.on("error", reject);
    server.listen(0, "127.0.0.1", () => {
      const addr = server.address();
      if (!addr || typeof addr === "string") {
        reject(new Error("failed to bind loopback port"));
        return;
      }
      resolve(addr);
    });
  });
}

app.whenReady().then(async () => {
  if (args.forceAxElectron) {
    app.setAccessibilitySupportEnabled(true);
  }
  installMenu();
  win = new BrowserWindow({
    width: 760,
    height: 440,
    x: 120,
    y: 120,
    show: true,
    title: "Electron Lexical AX Fixture",
    webPreferences: {
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true,
    },
  });
  await win.loadFile(path.join(__dirname, "index.html"));
  await win.webContents.executeJavaScript("Boolean(window.__lexicalFixture)", true);
  app.focus({ steal: true });
  win.show();
  win.focus();
  win.webContents.focus();
  const addr = await startServer();
  if (!args.readyFile) {
    throw new Error("--ready-file is required");
  }
  fs.mkdirSync(path.dirname(args.readyFile), { recursive: true });
  const payload = {
    pid: process.pid,
    bundle_id: "com.github.Electron",
    mode: "editor",
    editor: "electron-lexical",
    electron_version: process.versions.electron,
    chrome_version: process.versions.chrome,
    force_ax_renderer: args.forceAxRenderer,
    force_ax_electron: args.forceAxElectron,
    accessibility_support_enabled: app.isAccessibilitySupportEnabled(),
    bind_host: "127.0.0.1",
    bind_port: addr.port,
    window_is_key: win.isFocused(),
  };
  const tmp = `${args.readyFile}.tmp`;
  fs.writeFileSync(tmp, JSON.stringify(payload, null, 2));
  fs.renameSync(tmp, args.readyFile);
});

app.on("window-all-closed", () => {
  if (server) server.close();
  app.quit();
});

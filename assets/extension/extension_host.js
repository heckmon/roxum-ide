import * as roxum from "./roxum_api.js";
import { EventManager, ExtensionContext } from "./event.js";

const EXTENSIONS_DIR = "/storage/emulated/0/Android/data/com.roxum/files/extensions";

const eventManager = new EventManager();
const extensions = new Map();
const registeredCommands = new Map();
const pendingRequests = new Map();

const encoder = new TextEncoder();
const decoder = new TextDecoder();

const stdinReader = tjs.stdin.getReader();
const stdoutWriter = tjs.stdout.getWriter();
const stderrWriter = tjs.stderr.getWriter();

let stdoutQueue = Promise.resolve();
let stderrQueue = Promise.resolve();
let stdinBuffer = "";
let stdinDone = false;

let initialized = false;
let shuttingDown = false;
let shutdownRequested = false;
let shutdownStarted = false;
let nextRequestId = 0;

let currentCaller = null;

globalThis.__roxumEvents = eventManager;
globalThis.roxum = roxum;

eventManager.on("workspace.editorsChanged", (snap) => {
  roxum.__setEditors(snap.editors);
});

eventManager.on("workspace.foldersChanged", (snap) => {
  roxum.__setWorkspaceFolders(snap.folders);
});

Object.defineProperty(globalThis, "caller", {
  get: () => currentCaller,
  configurable: true,
});

function join(...parts) {
  return parts.join("/").replace(/\/+/g, "/");
}

async function readText(path) {
  const errors = [];

  if (typeof tjs.readTextFile === "function") {
    try {
      return await tjs.readTextFile(path);
    } catch (e) {
      errors.push("readTextFile: " + String(e));
    }
  }

  if (typeof tjs.readFile === "function") {
    try {
      const bytes = await tjs.readFile(path);
      return decoder.decode(bytes);
    } catch (e) {
      errors.push("readFile: " + String(e));
    }
  }

  throw new Error(errors.join(" | ") || "no file read API available");
}

function withCaller(caller, fn) {
  const previous = currentCaller;
  currentCaller = caller;
  try {
    return fn();
  } finally {
    currentCaller = previous;
  }
}

function writeMessage(message) {
  const line = encoder.encode(JSON.stringify(message) + "\n");
  stdoutQueue = stdoutQueue.then(() => stdoutWriter.write(line));
  return stdoutQueue;
}

function writeLog(text) {
  const line = encoder.encode(text + "\n");
  stderrQueue = stderrQueue.then(() => stderrWriter.write(line));
  return stderrQueue;
}

async function readLine() {
  while (true) {
    const nl = stdinBuffer.indexOf("\n");
    if (nl !== -1) {
      const line = stdinBuffer.slice(0, nl);
      stdinBuffer = stdinBuffer.slice(nl + 1);
      if (line.trim()) return line;
      continue;
    }

    if (stdinDone) return null;

    const { value, done } = await stdinReader.read();
    if (done) {
      stdinDone = true;
      continue;
    }

    stdinBuffer += typeof value === "string"
      ? value
      : decoder.decode(value, { stream: true });
  }
}

async function readLoop() {
  while (!shuttingDown && !shutdownRequested) {
    const line = await readLine();

    if (line === null) {
      logger.log("Flutter disconnected");
      break;
    }

    let message;
    try {
      message = JSON.parse(line);
    } catch (error) {
      logger.error("Invalid JSON received:", String(error));
      continue;
    }

    try {
      dispatchMessage(message);
    } catch (error) {
      logger.error("Dispatch failed:", String(error));
    }
  }

  logger.log("Message loop stopped");
}

function dispatchMessage(message) {
  switch (message.type) {
    case "response": {
      const key = String(message.id);
      const pending = pendingRequests.get(key);
      if (!pending) break;
      pendingRequests.delete(key);

      if (message.error) {
        pending.reject(new Error(String(message.error)));
      } else {
        pending.resolve(message.result);
      }
      break;
    }

    case "event": {
      Promise.resolve(eventManager.emit(message.event, message.data)).catch(
        (error) => logger.error(`Listener failed for ${message.event}:`, String(error))
      );
      break;
    }

    case "command": {
      handleCommand(message);
      break;
    }

    case "hostLoad":
    case "hostUnload":
      void handleHostCall(message);
      break;

    case "shutdown": {
      shutdownRequested = true;
      break;
    }

    default:
      logger.warn("Unknown message type:", message.type);
  }
}

async function handleHostCall(message) {
  const id = message.id;
  try {
    switch (message.type) {
      case "hostLoad":
        if (extensions.has(message.extId)) {
          await unloadExtension(message.extId);
        }
        await loadExtension(message.extId, message.dir, message.main);
        break;

      case "hostUnload":
        await unloadExtension(message.extId);
        break;
    }
    writeMessage({ type: "commandResponse", id, result: null });
  } catch (error) {
    writeMessage({ type: "commandResponse", id, error: String(error) });
  }
}

function rpcRequest(method, params = {}, caller = currentCaller) {
  if (!initialized || shuttingDown) {
    return Promise.reject(new Error("Roxum is not available"));
  }

  const id = String(++nextRequestId);

  return new Promise((resolve, reject) => {
    pendingRequests.set(id, { resolve, reject });

    writeMessage({
      type: "request",
      id,
      method,
      params,
      caller: caller ? { id: caller.id, path: caller.path } : null,
    }).catch((error) => {
      pendingRequests.delete(id);
      reject(error);
    });
  });
}

globalThis.__roxumRpc = { request: rpcRequest };

const commandManager = {
  register(command, callback) {
    if (typeof callback !== "function") {
      throw new TypeError("Command callback must be a function");
    }

    if (registeredCommands.has(command)) {
      throw new Error(`Command already registered: ${command}`);
    }

    registeredCommands.set(command, {
      callback,
      owner: currentCaller?.id ?? null,
    });

    logger.log(`Registered command: ${command}`);

    return {
      dispose() {
        if (registeredCommands.get(command)?.callback === callback) {
          registeredCommands.delete(command);
        }
      },
    };
  },
};

globalThis.__roxumCommands = commandManager;

function handleCommand(message) {
  const id = message.id;
  const command = message.command;
  const args = Array.isArray(message.args) ? message.args : [];

  const respond = (payload) => writeMessage({ type: "commandResponse", id, ...payload });

  const entry = registeredCommands.get(command);
  if (!entry) {
    respond({ error: `Unknown command: ${command}` });
    return;
  }

  let result;
  try {
    result = withCaller(
      entry.owner ? { id: entry.owner, path: "" } : currentCaller,
      () => entry.callback(...args)
    );
  } catch (error) {
    respond({ error: String(error) });
    return;
  }

  if (result && typeof result.then === "function") {
    result.then(
      (value) => respond({ result: value ?? null }),
      (error) => respond({ error: String(error) })
    );
    return;
  }

  respond({ result: result ?? null });
}

function fmt(args) {
  return args
    .map((a) => (typeof a === "string" ? a : safeStringify(a)))
    .join(" ");
}

function safeStringify(value) {
  try {
    return JSON.stringify(value);
  } catch {
    return String(value);
  }
}

const logger = {
  log: (...args) => void writeLog("[Roxum] " + fmt(args)),
  info: (...args) => void writeLog("[Roxum] " + fmt(args)),
  warn: (...args) => void writeLog("[Roxum WARN] " + fmt(args)),
  error: (...args) => void writeLog("[Roxum ERROR] " + fmt(args)),
};

globalThis.console = logger;

async function importModule(absolutePath) {
  try {
    return await import(absolutePath);
  } catch (firstError) {
    try {
      return await import("file://" + absolutePath);
    } catch {
      throw firstError;
    }
  }
}

async function loadExtension(id, extensionPath, main) {
  const absolutePath = join(extensionPath, main);
  const module = await importModule(absolutePath);
  await activateExtension(id, module, absolutePath);
  writeMessage({ type: "load", path: absolutePath });
}

async function activateExtension(id, module, path) {
  if (extensions.has(id)) {
    throw new Error(`Extension already loaded: ${id}`);
  }

  const context = new ExtensionContext(id);
  const instance = { id, module, context, state: "activating" };
  extensions.set(id, instance);

  const caller = { id, path };

  try {
    await withCallerAsync(caller, () => module.activate?.(context));
    instance.state = "active";
    logger.log(`Activated: ${id}`);
  } catch (error) {
    logger.error(`Activation failed: ${id}`, String(error));
    context.dispose();
    extensions.delete(id);
    throw error;
  }
}

async function withCallerAsync(caller, fn) {
  const previous = currentCaller;
  currentCaller = caller;
  try {
    return await fn();
  } finally {
    currentCaller = previous;
  }
}

async function unloadExtension(id) {
  const instance = extensions.get(id);
  if (!instance) return;

  logger.log(`Unloading: ${id}`);

  try {
    await withCallerAsync({ id, path: "" }, () => instance.module.deactivate?.());
  } catch (error) {
    logger.error(`Deactivation failed: ${id}`, String(error));
  }

  instance.context.dispose();
  for (const [command, entry] of registeredCommands) {
    if (entry.owner === id) registeredCommands.delete(command);
  }
  extensions.delete(id);
  logger.log(`Unloaded: ${id}`);
}

async function listDirectory(dir) {
  let iterable = tjs.readDir(dir);
  if (iterable && typeof iterable.then === "function") {
    iterable = await iterable;
  }

  const names = [];
  for await (const entry of iterable) {
    names.push(entry.name);
  }
  return names;
}

async function discoverExtensions() {
  const found = [];

  let names;
  try {
    names = await listDirectory(EXTENSIONS_DIR);
  } catch (error) {
    logger.error(`Cannot read ${EXTENSIONS_DIR}: ${String(error)}`);
    return found;
  }

  for (const name of names) {
    if (name === "." || name === "..") continue;

    const extensionPath = join(EXTENSIONS_DIR, name);

    let manifest;
    try {
      manifest = JSON.parse(await readText(join(extensionPath, "package.json")));
    } catch (error) {
      logger.error(`Cannot read ${name}/package.json: ${String(error)}`);
      continue;
    }

    if (!manifest.name) {
      logger.log(`Skipping invalid extension: ${name}`);
      continue;
    }

    const atIndex = name.lastIndexOf("@");
    if (atIndex <= 0) {
      logger.warn(`Skipping extension with unexpected directory name: ${name}`);
      continue;
    }

    found.push({
      id: name.slice(0, atIndex),
      path: extensionPath,
      main: manifest.main ?? null,
    });
  }

  return found;
}

async function shutdown() {
  if (shutdownStarted) return;
  shutdownStarted = true;

  logger.log("Shutting down extension runtime...");

  for (const id of [...extensions.keys()].reverse()) {
    await unloadExtension(id);
  }

  eventManager.dispose();
  registeredCommands.clear();
  pendingRequests.clear();

  shuttingDown = true;
  logger.log("Extension runtime stopped");
}

async function start() {
  logger.log("Starting txiki extension runtime...");

  const firstLine = await readLine();
  const initialization = firstLine ? JSON.parse(firstLine) : null;

  if (!initialization || initialization.type !== "initialize") {
    throw new Error("Invalid initialization message");
  }

  if (initialization.protocolVersion !== 1) {
    throw new Error(`Unsupported protocol version: ${initialization.protocolVersion}`);
  }

  roxum.__setEditors(initialization.editors ?? []);
  roxum.__setWorkspaceFolders(initialization.workspaceFolders ?? []);
  initialized = true;

  const loop = readLoop();

  await writeMessage({ type: "initialized", protocolVersion: 1 });
  logger.log("Connected to Flutter through stdio");

  const installed = await discoverExtensions();

  for (const extension of installed) {
    if (!extension.main) {
      logger.log(`${extension.id}: manifest only, no code to load`);
      continue;
    }
    try {
      await loadExtension(extension.id, extension.path, extension.main);
    } catch (error) {
      logger.error(`Could not load ${extension.id}:`, String(error));
    }
  }

  await writeMessage({ type: "ready", activeExtensions: extensions.size });
  logger.log(`Runtime ready. ${extensions.size} extension(s) active.`);

  await loop;
  await shutdown();
}

start().catch(async (error) => {
  logger.error("Fatal runtime error:", String(error));
  try {
    await writeMessage({ type: "fatal", error: String(error) });
  } finally {
    tjs.exit(1);
  }
});
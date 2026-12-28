import * as std from "qjs:std";
import * as os from "qjs:os";
import * as roxum from "./roxum_api.js";
import { EventManager, ExtensionContext } from "./event.js";

const eventManager = new EventManager();
const receivedResponses = new Map();
const extensions = new Map();
const registeredCommands = new Map();

const EXTENSIONS_DIR = "/storage/emulated/0/Android/data/com.roxum/files/extensions";

let initialized = false;
let shuttingDown = false;
let nextRequestId = 0;
let shutdownRequested = false;
let shutdownStarted = false;

globalThis.__roxumEvents = eventManager;
globalThis.roxum = roxum;

eventManager.on("workspace.editorsChanged", (snap) => {
  roxum.__setEditors(snap.editors);
});

eventManager.on("workspace.foldersChanged", (snap) => {
  roxum.__setWorkspaceFolders(snap.folders);
});

function join(...parts) {
  return parts.join("/").replace(/\/+/g, "/");
}

function resolve(path) {
  if (path.startsWith("/")) {
    return path;
  }

  return join(os.getcwd(), path);
}

function writeMessage(message) {
  std.out.puts(JSON.stringify(message) + "\n");
  std.out.flush();
}

function readMessage() {
  while (true) {
    const line = std.in.getline();

    if (line === null) {
      return null;
    }

    if (!line.trim()) {
      continue;
    }

    try {
      return JSON.parse(line);
    } catch (error) {
      logger.error("Invalid JSON received:", String(error));
    }
  }
}

function dispatchMessage(message) {
  switch (message.type) {
    case "response": {
      receivedResponses.set(String(message.id), message);
      break;
    }

    case "event": {
      eventManager.emit(message.event, message.data);
      break;
    }

    case "command": {
      handleCommand(message);
      break;
    }

    case "shutdown": {
      shutdownRequested = true;
      break;
    }

    default:
      logger.warn(
        "Unknown message type:",
        message.type
      );
  }
}

const commandManager = {
  register(command, callback) {
    if (typeof callback !== "function") {
      throw new TypeError("Command callback must be a function");
    }

    if (registeredCommands.has(command)) {
      throw new Error(`Command already registered: ${command}`);
    }

    registeredCommands.set(command, callback);

    logger.log(`Registered command: ${command}`);

    return {
      dispose() {
        if (registeredCommands.get(command) === callback) {
          registeredCommands.delete(command);
          logger.log(`Unregistered command: ${command}`);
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

  try {
    const callback = registeredCommands.get(command);

    if (!callback) {
      throw new Error(`Unknown command: ${command}`);
    }

    const result = callback(...args);

    if (result && typeof result.then === "function") {
      result.then(
        (value) => {
          writeMessage({
            type: "commandResponse",
            id,
            result: value ?? null,
          });
        },
        (error) => {
          writeMessage({
            type: "commandResponse",
            id,
            error: String(error),
          });
        }
      );

      return;
    }

    writeMessage({
      type: "commandResponse",
      id,
      result: result ?? null,
    });
  } catch (error) {
    writeMessage({
      type: "commandResponse",
      id,
      error: String(error),
    });
  }
}


function messageLoop() {
  logger.log("Entering message loop");

  while (!shuttingDown && !shutdownRequested) {
    const message = readMessage();

    if (message === null) {
      logger.log("Flutter disconnected");
      break;
    }

    dispatchMessage(message);
  }

  logger.log("Message loop stopped");
}

function waitForResponse(id) {
  const key = String(id);

  if (receivedResponses.has(key)) {
    const response = receivedResponses.get(key);
    receivedResponses.delete(key);

    if (response.error) {
      throw new Error(String(response.error));
    }

    return response.result;
  }

  while (!shuttingDown) {
    const message = readMessage();

    if (message === null) {
      throw new Error("Roxum host disconnected");
    }

    if (message.type === "response") {
      const responseId = String(message.id);

      if (responseId === key) {
        if (message.error) {
          throw new Error(String(message.error));
        }

        return message.result;
      }

      receivedResponses.set(responseId, message);
      continue;
    }

    dispatchMessage(message);
  }

  throw new Error("Roxum runtime is shutting down");
}

function rpcRequest(method, params = {}, caller) {
  if (!initialized || shuttingDown) {
    return Promise.reject(
      new Error("Roxum is not available")
    );
  }

  const id = String(++nextRequestId);

  try {
    writeMessage({
      type: "request",
      id,
      method,
      params,
      caller: { id: caller.id, path: caller.path },
    });

    const result = waitForResponse(id);

    return Promise.resolve(result);
  } catch (error) {
    return Promise.reject(error);
  }
}

function requestSync(method, params = {}, caller) {
  if (!initialized || shuttingDown) {
    throw new Error("Roxum is not available");
  }
  const id = String(++nextRequestId);
  writeMessage({
    type: "request",
    id,
    method,
    params,
    caller: { id: caller.id, path: caller.path },
  });
  return waitForResponse(id);
}

globalThis.__roxumRpc = {
  request: rpcRequest,
  requestSync,
};

const logger = {
  log(...args) {
    std.err.puts("[Roxum] " + args.join(" ") + "\n");
    std.err.flush();
  },

  error(...args) {
    std.err.puts("[Roxum ERROR] " + args.join(" ") + "\n");
    std.err.flush();
  },

  warn(...args) {
    std.err.puts("[Roxum WARN] " + args.join(" ") + "\n");
    std.err.flush();
  },

  info(...args) {
    std.err.puts("[Roxum] " + args.join(" ") + "\n");
    std.err.flush();
  },
};

globalThis.console = logger;

async function loadExtension(id, extensionPath, main) {
  const absolutePath = resolve(join(extensionPath, main));
  const module = await import(absolutePath);
  await activateExtension(id, module, absolutePath);
  writeMessage({ type: "load", path: absolutePath });
}

async function unloadExtension(id) {
  const instance = extensions.get(id);

  if (!instance) {
    return;
  }

  logger.log(`Unloading: ${id}`);

  try {
    await instance.module.deactivate?.();
  } catch (error) {
    logger.error(
      `Deactivation failed: ${id}`,
      String(error)
    );
  }

  instance.context.dispose();
  extensions.delete(id);

  logger.log(`Unloaded: ${id}`);
}

async function activateExtension(id, module, path) {
  if (extensions.has(id)) {
    throw new Error(`Extension already loaded: ${id}`);
  }

  const context = new ExtensionContext(id);

  const instance = { id, module, context, state: "activating" };
  extensions.set(id, instance);
  const caller = { id, path };
  globalThis.caller = caller;

  try {
    await module.activate?.(context);
    instance.state = "active";
    logger.log(`Activated: ${id}`);
  } catch (error) {
    logger.error(`Activation failed: ${id}`, String(error));
    context.dispose();
    extensions.delete(id);
    throw error;
  }
}

async function shutdown() {
  if (shutdownStarted || shuttingDown) {
    return;
  }

  shutdownStarted = true;

  logger.log("Shutting down extension runtime...");

  for (const id of [...extensions.keys()].reverse()) {
    await unloadExtension(id);
  }

  eventManager.dispose();
  registeredCommands.clear();
  receivedResponses.clear();

  shuttingDown = true;

  logger.log("Extension runtime stopped");
}

async function discoverExtensions() {
  const found = [];

  const [entries, err] = os.readdir(EXTENSIONS_DIR);
  if (err !== 0) {
    logger.error(`Cannot read ${EXTENSIONS_DIR}: errno ${err}`);
    return found;
  }

  for (const entry of entries) {
    if (entry === "." || entry === "..") continue;

    const extensionPath = join(EXTENSIONS_DIR, entry);
    const source = std.loadFile(join(extensionPath, "package.json"));

    if (source === null) {
      logger.log(`Skipping ${entry}: no package.json`);
      continue;
    }

    try {
      const manifest = JSON.parse(source);

      if (!manifest.name || !manifest.main) {
        logger.log(`Skipping invalid extension: ${entry}`);
        continue;
      }

      found.push({
        id: `${manifest.publisher ?? "unknown"}.${manifest.name}`,
        path: extensionPath,
        main: manifest.main,
      });
    } catch (error) {
      logger.error(`Bad package.json in ${entry}: ${error}`);
    }
  }

  return found;
}

async function start() {
  logger.log("Starting QuickJS extension runtime...");

  const initialization = readMessage();

  if (!initialization || initialization.type !== "initialize") {
    throw new Error("Invalid initialization message");
  }

  if (initialization.protocolVersion !== 1) {
    throw new Error(
      `Unsupported protocol version: ${initialization.protocolVersion}`
    );
  }

  roxum.__setEditors(initialization.editors ?? []);
  roxum.__setWorkspaceFolders(initialization.workspaceFolders ?? []);
  initialized = true;

  writeMessage({
    type: "initialized",
    protocolVersion: 1,
  });

  logger.log("Connected to Flutter through stdio");

  const installedExtensions = await discoverExtensions();

  for (const extension of installedExtensions) {
    try {
      await loadExtension(
        extension.id,
        extension.path,
        extension.main
      );
    } catch (error) {
      logger.error(
        `Could not load ${extension.id}:`,
        String(error)
      );
    }
  }

  writeMessage({
    type: "ready",
    activeExtensions: extensions.size,
  });

  logger.log(
    `Runtime ready. ${extensions.size} extension(s) active.`
  );

  messageLoop();
  await shutdown();
}

start().catch((error) => {
  logger.error("Fatal runtime error:", String(error));

  writeMessage({
    type: "fatal",
    error: String(error),
  });

  std.exit(1);
});
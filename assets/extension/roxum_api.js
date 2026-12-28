const state = { editors: [], workspaceFolders: [] };
const handles = new Map();

export function __setEditors(editors) { state.editors = editors ?? []; }
export function __setWorkspaceFolders(folders) { state.workspaceFolders = folders ?? []; }

function request(method, params = {}) {
  if (!globalThis.__roxumRpc) {
    throw new Error("Roxum runtime is not initialized");
  }

  const caller = globalThis.caller;

  return globalThis.__roxumRpc.request(method, params, caller);
}

function subscribe(event, callback) {
  const disposable = globalThis.__roxumEvents.on(event, callback);
  let disposed = false;
  request("events.subscribe", { event }).catch(() => {});

  return {
    dispose() {
      if (disposed) return;
      disposed = true;
      disposable.dispose?.();
      request("events.unsubscribe", { event }).catch(() => {});
    },
  };
}

function editorById(id) {
  return handleFor(state.editors.find((e) => e.id === id));
}

function activeEditor() {
  return handleFor(state.editors.find((e) => e.isActive));
}

function requestSync(method, params = {}) {
  return globalThis.__roxumRpc.requestSync(method, params, globalThis.caller);
}

export const window = {
  showLoadingMessage(message, progress) {
    return request("window.showLoadingMessage", {
      message: String(message),
      progress: progress
    });
  },

  showInformationMessage(message, persisting) {
    return request("window.showInformationMessage", {
      message: String(message),
      persisting: persisting
    });
  },

  showWarningMessage(message, persisting) {
    return request("window.showWarningMessage", {
      message: String(message, persisting),
    });
  },

  showErrorMessage(message, persisting) {
    return request("window.showErrorMessage", {
      message: String(message, persisting),
    });
  },

  openWebview(viewType, filePath, title) {
    return request("window.openWebview", { viewType, filePath, title });
  },

  openWebviewSync(viewType, filePath, title) {
    return requestSync("window.openWebview", { viewType, filePath, title });
  },

  postWebviewMessage(viewType, filePath, message) {
    return request("webview.post", {
      key: `${viewType}::${filePath}`,
      message: String(message),
    });
  },

  postWebviewMessageSync(viewType, filePath, message) {
    return requestSync("webview.post", {
      key: `${viewType}::${filePath}`,
      message: String(message),
    });
  },

  onDidReceiveWebviewMessage(viewType, callback) {
    return subscribe("webview.message", ({ key, message }) => {
      if (key.startsWith(`${viewType}::`)) {
        callback(key.slice(viewType.length + 2), message);
      }
    });
  },

  registerWebviewProvider(viewType, resolve) {
    return commands.registerCommand(`__webview.resolve:${viewType}`, resolve);
  },
};

export const lsp = {
  register(provider) {
    if (!provider) {
      throw new TypeError("No LSP provider found!");
    }

    if (!provider.fileExtensions) {
      throw new TypeError("No fileExtensions found!\nProvide an array of file extensions that invoke this LSP.");
    }
    
    if (!provider.command) {
      throw new TypeError("Activation command is required!");
    }
    
    if (!provider.install) {
      throw new TypeError("No installation command found!");
    }
    
    if (!provider.uninstall) {
      throw new TypeError("Uninstallation command is required!");
    }
    
    let id;
    request("lsp.register", provider).then((r) => id = r.id);
    return {
      id,
      dispose() {
        return request("lsp.unregister", {"id": id});
      }
    }
  },

  unregister(id) {
    return request("lsp.unregister", {"id": id});
  }
}

export const env = {
  getClipboardText() {
    return request("env.getClipboard");
  },

  setClipboardText(text) {
    return request("env.setClipboard", {
      text: String(text)
    });
  },
}


// TODO
export const alpine = {
  setEnvironmentVariable(key, value) {
    return request("env.setVariable", {
      key: String(key),
      value: String(value)
    });
  },

  getEnvironmentVariable() {
    return request("env.getVariable");
  }
}

export const workspace = {
  getWorkspaceItems() {
    return request("workspace.getWorkspaceItems");
  },

  listDirectory(path) {
    return request("workspace.listDirectory", {
      path: path
    });
  },

  get visibleTextEditors() {
    return state.editors.map(handleFor);
  },

  get activeTextEditor() {
    return activeEditor();
  },

  get workspaceFolders() {
    return state.workspaceFolders;
  },

  readTextFile(path) {
    return request("workspace.readTextFile", { path });
  },

  readTextFileSync(path) {
    return requestSync("workspace.readTextFile", { path });
  },

  onDidChangeWorkspaceFolders(callback) {
    return subscribe("workspace.onDidChangeWorkspaceFolders", callback);
  },

  openTextDocument(path) {
    return request("workspace.openTextDocument", {
      path: path
    });
  },

  onDidChangeActiveTextEditor(callback) {
    return subscribe("workspace.onDidChangeActiveTextEditor", () =>
      callback(activeEditor())
    );
  },

  onDidOpenTextDocument(callback) {
    return subscribe("workspace.onDidOpenTextDocument", ({ id }) => {
      const editor = editorById(id);
      if (editor) callback(editor.document);
    });
  },

  onDidCloseTextDocument(callback) {
    return subscribe("workspace.onDidCloseTextDocument", ({ id }) =>
      callback(id)
    );
  },

  onDidChangeTextDocument(callback) {
    return subscribe("workspace.textDocumentChanged", callback);
  },
};

export const commands = {
  registerCommand(command, callback) {
    if (!globalThis.__roxumCommands) {
      throw new Error("Command manager is not initialized");
    }

    return globalThis.__roxumCommands.register(
      command,
      callback
    );
  },

  executeCommand(command, ...args) {
    return request("commands.executeCommand", {
      command,
      args,
    });
  },
};

export const events = {
  on(event, callback) {
    return globalThis.__roxumEvents.on(event, callback);
  },
};

class TextDocument {
  #id;
  constructor(id) { this.#id = id; }

  get fileName() { return this.#info().fileName; }
  get lineCount() { return this.#info().lineCount; }
  get languageId() { return this.#info().languageId; }
  get isUntitled() { return false; }
  #info() {
    const info = handles.get(this.#id)?._info;
    if (!info) throw new Error(`Editor closed: ${this.#id}`);
    return info;
  }

  getText(range) {
    return request("editor.getText", {
      editorId: this.#id,
      range: range ? serializeRange(range) : undefined,
    });
  }

  setText(text) {
    return request("editor.setText", {
      editorId: this.#id,
      text: text,
    });
  }

  lineAt(line) {
    return request("editor.lineAt", { editorId: this.#id, line }).then(
      (text) => ({ text, lineNumber: line })
    );
  }

  save() {
    return request("editor.save", { editorId: this.#id });
  }
}

class TextEditor {
  #id;
  constructor(id) { this.#id = id; this._info = null; }

  get document() { return new TextDocument(this.#id); }
  get isActive() { return this._info?.isActive ?? false; }
  get viewColumn() { return 1; }

  selection() {
    return request("editor.getSelection", { editorId: this.#id }).then(
      (s) => new Range(s.start.line, s.start.character, s.end.line, s.end.character)
    );
  }

  setSelection(range) {
    return request("editor.setSelection", {
      editorId: this.#id,
      start: { line: range.start.line, character: range.start.character },
      end: { line: range.end.line, character: range.end.character },
    });
  }

  edit(builder) {
    const edits = [];
    builder({
      replace: (where, text) => edits.push({ ...serializeRange(where), text: String(text) }),
      insert: (pos, text) => edits.push({ ...serializeRange(new Range(pos, pos)), text: String(text) }),
      delete: (where) => edits.push({ ...serializeRange(where), text: "" }),
    });
    return request("editor.applyEdits", { editorId: this.#id, edits });
  }

  revealRange(range) {
    return request("editor.revealLine", {
      editorId: this.#id,
      line: range.start.line,
    });
  }

  close() {
    return request("workspace.closeEditor", { id: this.#id });
  }
}

function serializeRange(r) {
  return {
    startLine: r.start.line,
    startCharacter: r.start.character,
    endLine: r.end.line,
    endCharacter: r.end.character,
  };
}

function handleFor(info) {
  if (!info) return undefined;
  let h = handles.get(info.id);
  if (!h) {
    h = new TextEditor(info.id);
    handles.set(info.id, h);
  }
  h._info = info;
  return h;
}

class Position {
  constructor(line, character) {
    this.line = line;
    this.character = character;
  }
}

class Range {
  constructor(startLine, startChar, endLine, endChar) {
    if (startLine instanceof Position) {
      this.start = startLine;
      this.end = startChar;
    } else {
      this.start = new Position(startLine, startChar);
      this.end = new Position(endLine, endChar);
    }
  }
}
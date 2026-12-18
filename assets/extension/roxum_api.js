const state = { editors: [] };
const handles = new Map();

globalThis.__roxumEvents.on("window.editorsChanged", (snap) => {
  state.editors = snap.editors;
});

function request(method, params = {}) {
  if (!globalThis.__roxumRpc) {
    throw new Error("Roxum runtime is not initialized");
  }

  return globalThis.__roxumRpc.request(method, params);
}

export const window = {
  showInformationMessage(message) {
    return request("window.showInformationMessage", {
      message: String(message),
    });
  },

  showWarningMessage(message) {
    return request("window.showWarningMessage", {
      message: String(message),
    });
  },

  showErrorMessage(message) {
    return request("window.showErrorMessage", {
      message: String(message),
    });
  },
};

export const env = {
  getClipboardText() {
    return request("env.getClipboard");
  },

  setClipboardText(text) {
    return request("env.setClipboard", {
      text: String(text)
    });
  },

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
  getWorkspaceFolders() {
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
    return handleFor(state.editors.find((e) => e.isActive));
  },

  openTextDocument(path) {
    return request("workspace.openTextDocument", {
      path: path
    });
  },

  onDidChangeTextDocument(callback) {
    const event = "workspace.textDocumentChanged";
    const disposable = globalThis.__roxumEvents.on(event, callback);
    request("events.subscribe", { event }).catch(() => {});

    return {
      dispose() {
        disposable.dispose?.();
        request("events.unsubscribe", { event }).catch(() => {});
      },
    };
  }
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
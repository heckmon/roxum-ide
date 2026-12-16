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

export const editor = {
  getText() {
    return request("editor.getText");
  },

  setText(text) {
    return request("editor.setText", {
      text: String(text),
    });
  },
};

export const workspace = {
  getWorkspaceFolders() {
    return request("workspace.getWorkspaceFolders");
  },

  onDidChangeTextDocument(callback) {
    return globalThis.__roxumEvents.on(
      "workspace.textDocumentChanged",
      callback
    );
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

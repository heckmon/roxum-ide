import * as roxum from "roxum";

export function activate(context) {
  context.subscriptions.push(
    roxum.workspace.onDidChangeActiveTextEditor((editor) => {
      console.log("active:", editor?.document.fileName ?? "none");
    }),
    
    roxum.workspace.onDidOpenTextDocument((doc) => {
      console.log("opened:", doc.fileName);
    }),

    roxum.workspace.onDidChangeWorkspaceFolders(({ added, removed }) => {
      console.log("folders +", added.length, "-", removed.length);
    }),

    roxum.lsp.register({
      languageId: 'python',
      fileExtensions: ['py', 'pyi'],
      command: 'ty',
      args: ['server'],
      install: 'command -v ty >/dev/null 2>&1 || (wget -qO- https://astral.sh/ty/install.sh | sh)',
      uninstall: 'rm ~/.local/bin/ty'
    })
  );


  const editor = roxum.window.activeTextEditor;
  if (editor) console.log("already open:", editor.document.fileName);
}

export function deactivate() {
  console.log("Extension deactivated!");
}
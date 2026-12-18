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
  );

  const editor = roxum.window.activeTextEditor;
  if (editor) console.log("already open:", editor.document.fileName);
}

export function deactivate() {
  console.log("Extension deactivated!");
}
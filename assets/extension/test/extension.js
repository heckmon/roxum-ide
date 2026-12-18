import * as roxum from "roxum";

export async function activate(context) {
  console.log("Extension activated!");
  roxum.window.showInformationMessage("Info");
  roxum.window.showWarningMessage("Warning");
  roxum.window.showErrorMessage("Error");

  // const documentListener = roxum.workspace.onDidChangeTextDocument((event) => {
  //   console.log("Document changed:", event.contentChanges[0].text);

  //   roxum.window.showInformationMessage(
  //     "Document changed!"
  //   );
  // });

  // context.subscriptions.push(documentListener);

  // const helloCommand = roxum.commands.registerCommand(
  //   "example.hello",
  //   () => {
  //     console.log("Hello command executed!");

  //     roxum.window.showInformationMessage(
  //       "Hello from Roxum extension!"
  //     );
  //   }
  // );

  // context.subscriptions.push(helloCommand);
}

export function deactivate() {
  console.log("Extension deactivated!");
}

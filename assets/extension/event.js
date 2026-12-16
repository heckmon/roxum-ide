
export class Disposable {
  constructor(callback) {
    this.callback = callback;
    this.isDisposed = false;
  }

  dispose() {
    if (this.isDisposed) return;

    this.isDisposed = true;

    const callback = this.callback;
    this.callback = undefined;

    callback?.();
  }

  static from(...disposables) {
    return new Disposable(() => {
      for (const disposable of [...disposables].reverse()) {
        disposable?.dispose();
      }
    });
  }
}

export class EventManager {
  constructor() {
    this.listeners = new Map();
  }

  on(event, callback) {
    if (typeof callback !== "function") {
      throw new TypeError("Event callback must be a function");
    }

    if (!this.listeners.has(event)) {
      this.listeners.set(event, new Set());
    }

    const callbacks = this.listeners.get(event);
    callbacks.add(callback);

    return new Disposable(() => {
      callbacks.delete(callback);

      if (callbacks.size === 0) {
        this.listeners.delete(event);
      }
    });
  }

  emit(event, data) {
    const callbacks = this.listeners.get(event);

    if (!callbacks) return;

    for (const callback of [...callbacks]) {
      try {
        const result = callback(data);

        if (result && typeof result.catch === "function") {
          result.catch((error) => {
            console.error(
              `Event listener failed (${event}):`,
              error
            );
          });
        }
      } catch (error) {
        console.error(
          `Event listener failed (${event}):`,
          error
        );
      }
    }
  }

  dispose() {
    this.listeners.clear();
  }
}

export class ExtensionContext {
  constructor(extensionId) {
    this.extensionId = extensionId;
    this.subscriptions = [];
  }

  dispose() {
    for (const subscription of [...this.subscriptions].reverse()) {
      try {
        subscription?.dispose();
      } catch (error) {
        console.error(
          `Failed to dispose subscription in ${this.extensionId}:`,
          error
        );
      }
    }

    this.subscriptions.length = 0;
  }
}

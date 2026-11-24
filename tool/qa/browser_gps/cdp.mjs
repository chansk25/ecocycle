// Minimal Chromium DevTools Protocol client. Only connects to our new test profile.
export class Cdp {
  static async connect(url) {
    const cdp = new Cdp(new WebSocket(url));
    await new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error('Test browser connection timed out.')), 10000);
      cdp.socket.addEventListener('open', () => { clearTimeout(timer); resolve(); }, { once: true });
      cdp.socket.addEventListener('error', () => { clearTimeout(timer); reject(new Error('Could not connect to the test browser.')); }, { once: true });
    });
    return cdp;
  }
  constructor(socket) {
    this.socket = socket;
    this.sequence = 0;
    this.pending = new Map();
    this.onClose = () => {};
    this.onEvent = () => {};
    socket.addEventListener('message', event => {
      const response = JSON.parse(event.data);
      if (response.method) { this.onEvent(response); return; }
      const request = this.pending.get(response.id);
      if (!request) return;
      this.pending.delete(response.id); clearTimeout(request.timer);
      if (response.error) request.reject(new Error(response.error.message));
      else request.resolve(response.result);
    });
    socket.addEventListener('close', () => {
      for (const request of this.pending.values()) {
        clearTimeout(request.timer); request.reject(new Error('The test browser was closed.'));
      }
      this.pending.clear(); this.onClose();
    });
  }
  send(method, params = {}, sessionId) {
    if (this.socket.readyState !== WebSocket.OPEN) return Promise.reject(new Error('The test browser is disconnected.'));
    const id = ++this.sequence;
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => { this.pending.delete(id); reject(new Error(`Browser command timed out: ${method}`)); }, 10000);
      this.pending.set(id, { resolve, reject, timer });
      this.socket.send(JSON.stringify({ id, method, params, ...(sessionId ? { sessionId } : {}) }));
    });
  }
}

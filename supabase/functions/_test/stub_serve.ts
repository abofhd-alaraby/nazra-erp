// بديل محلي لـstd/http/server.ts: بيلتقط الـhandler بدل ما يفتح منفذ.
export function serve(handler: unknown) {
  (globalThis as unknown as { __handler: unknown }).__handler = handler;
  return {
    finished: Promise.resolve(),
    shutdown: async () => {},
    ref: () => {},
    unref: () => {},
  };
}
export default serve;

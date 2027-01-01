import { start } from "./here.mjs";

const { port, stop } = await start({}, Number(process.argv[2]) || 0);
console.log(`http://127.0.0.1:${port}`);
for (const end of ["SIGTERM", "SIGINT"]) process.on(end, () => { stop(); process.exit(0); });
setInterval(() => {}, 1 << 30);

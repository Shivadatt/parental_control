// device-session-state: read-only Child-device watchdog session-state endpoint.
// verify_jwt=false; this function authenticates every request via requireDevice.
import { defaultDeps, handler } from "./handler.ts";

Deno.serve((req: Request): Promise<Response> => handler(req, defaultDeps()));

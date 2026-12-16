// remote-session: parent consent flow, session lifecycle and ICE config.
import { handler } from "./handler.ts";

Deno.serve((req: Request): Promise<Response> => handler(req));

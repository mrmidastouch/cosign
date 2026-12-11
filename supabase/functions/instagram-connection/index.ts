import { createInstagramConnectionHandler } from "../_shared/instagram-connection.mjs";

Deno.serve(createInstagramConnectionHandler({ env: Deno.env.toObject() }));

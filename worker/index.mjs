// Serves docs/ for the Zerm website. Host rules live in hosts.mjs: the Workers runtime
// accepts only handlers as named exports of the entry module.
import { legacyRedirect } from "./hosts.mjs";

export default {
  async fetch(request, env) {
    return legacyRedirect(request) ?? env.ASSETS.fetch(request);
  },
};

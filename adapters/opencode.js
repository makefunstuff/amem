// OpenCode loads this file from its user plugins directory.
import { spawnSync } from "node:child_process";
import { homedir } from "node:os";
import { join } from "node:path";

export const Amem = async ({ client, directory }) => {
  function hook(event) {
    const result = spawnSync(join(homedir(), ".local/bin/amem"), ["hook", "opencode"], {
      cwd: directory, input: JSON.stringify({ cwd: directory, ...event }),
      encoding: "utf8", timeout: 5000,
    });
    return result.status === 0 ? result.stdout.trim() : "";
  }

  return {
    "experimental.chat.system.transform": async (_input, output) => {
      const context = hook({ hook_event_name: "SessionStart" });
      if (context) output.system.push(context);
    },
    event: async ({ event }) => {
      if (event.type !== "message.updated") return;
      const m = event.properties.info;
      if (m.role !== "assistant" || !m.time?.completed || m.finish !== "stop" || m.error || m.summary) return;
      try {
        const { data } = await client.session.message({ path: { id: m.sessionID, messageID: m.id } });
        const text = data?.parts?.filter(p => p.type === "text" && !p.synthetic && !p.ignored)
          .map(p => p.text).join("\n");
        if (text) hook({ hook_event_name: "Stop", last_assistant_message: text });
      } catch {
        // A message may already have been deleted. Never block the session.
      }
    },
  };
};

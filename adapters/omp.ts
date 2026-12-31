import { spawnSync } from "node:child_process";
import { homedir } from "node:os";
import { join } from "node:path";
import type { ExtensionAPI } from "@oh-my-pi/pi-coding-agent";

function hook(cwd: string, event: object) {
  const result = spawnSync(join(homedir(), ".local/bin/amem"), ["hook", "omp"], {
    cwd, input: JSON.stringify({ cwd, ...event }), encoding: "utf8", timeout: 5000,
  });
  return result.status === 0 ? result.stdout.trim() : "";
}

export default function (pi: ExtensionAPI) {
  pi.on("before_agent_start", (event, ctx) => {
    const content = hook(ctx.cwd, { hook_event_name: "UserPromptSubmit", prompt: event.prompt });
    if (content) return { message: { customType: "shared-memory", content, display: false } };
  });
  pi.on("agent_end", (event, ctx) => {
    const last = event.messages.at(-1);
    if (last?.role !== "assistant" || last.stopReason !== "stop") return;
    const text = last.content.flatMap(p => p.type === "text" ? [p.text] : []).join("\n");
    if (text) hook(ctx.cwd, { hook_event_name: "Stop", last_assistant_message: text });
  });
}

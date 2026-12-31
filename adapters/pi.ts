// Shared memory for Pi. Read/write via stdin, including in headless mode.
import { spawnSync } from "node:child_process";
import { homedir } from "node:os";
import { join } from "node:path";
import { Type } from "@earendil-works/pi-ai";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

const binary = join(homedir(), ".local", "bin", "amem");

function run(cwd: string, args: string[], input: string) {
  const result = spawnSync(binary, args, { cwd, input, encoding: "utf8", timeout: 5000 });
  if (result.status !== 0) throw new Error(result.stderr?.trim() || "amem is unavailable");
  return result.stdout.trim();
}

function hook(cwd: string, fields: object) {
  try {
    return run(cwd, ["hook", "pi"], JSON.stringify({ cwd, ...fields }));
  } catch {
    return "";
  }
}

export default function (pi: ExtensionAPI) {
  let finalText = "";
  pi.on("before_agent_start", (event, ctx) => {
    finalText = "";
    const content = hook(ctx.cwd, { hook_event_name: "UserPromptSubmit", prompt: event.prompt });
    if (content) return { message: { customType: "shared-memory", content, display: false } };
  });
  pi.on("agent_end", (event) => {
    const m = event.messages[event.messages.length - 1];
    finalText = m?.role === "assistant" && m.stopReason === "stop"
      ? m.content.flatMap(c => c.type === "text" ? [c.text] : []).join("\n") : "";
  });
  pi.on("agent_settled", (event, ctx) => {
    if (!event.aborted && finalText) {
      hook(ctx.cwd, { hook_event_name: "Stop", last_assistant_message: finalText });
    }
    finalText = "";
  });

  pi.registerTool({
    name: "memory_recall", label: "Recall shared memory",
    description: "Search the current project and global notes across harnesses and computers.",
    parameters: Type.Object({ query: Type.String() }),
    async execute(_id, args, _signal, _update, ctx) {
      const text = run(ctx.cwd, ["search", "-"], args.query) || "No matches.";
      return { content: [{ type: "text", text }], details: {} };
    }
  });
  pi.registerTool({
    name: "memory_retain", label: "Save shared memory",
    description: "Save one durable, verified project note. Never include secrets or private data.",
    parameters: Type.Object({ content: Type.String() }),
    async execute(_id, args, _signal, _update, ctx) {
      const id = run(ctx.cwd, ["add", "--from", "pi", "-"], args.content);
      return { content: [{ type: "text", text: "Shared note " + id }], details: {} };
    }
  });
}

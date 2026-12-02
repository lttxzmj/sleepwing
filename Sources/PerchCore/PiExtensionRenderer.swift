import Foundation

public enum PiExtensionRenderer {
    public static func render(relayPath: String) -> String {
        let relay = javaScriptStringLiteral(relayPath)
        return """
        // Perch integration
        // Sends only event name, session identifier, cwd, the hosting terminal's
        // device name, and timestamp to the local Perch relay.
        import { spawn, execFileSync } from "node:child_process"

        // The relay is spawned detached (so terminal signals never reach it),
        // which severs its controlling tty. This process is the one attached
        // to the terminal, so capture the device basename once here — stdin
        // is the hosting terminal — for the exact-tab return route.
        let controllingTTY = ""
        try {
          const name = execFileSync("/usr/bin/tty", { stdio: ["inherit", "pipe", "ignore"] })
            .toString().trim().replace("/dev/", "")
          if (/^ttys[0-9]+$/.test(name)) controllingTTY = name
        } catch {
          // Not attached to a terminal: the route is simply omitted.
        }

        export default function (pi) {
          let lastRunFailed = false
          let lastLivenessSentAt = 0
          let heartbeat
          const pending = []
          let delivering = false
          const relay = \(relay)
          const drain = () => {
            if (delivering || pending.length === 0) return
            delivering = true
            const payload = pending.shift()
            let finished = false
            const finish = () => {
              if (finished) return
              finished = true
              delivering = false
              drain()
            }
            try {
              const child = spawn("/bin/sh", [relay, "pi", payload], { stdio: "ignore", detached: true })
              child.once("error", finish)
              child.once("close", finish)
              child.unref()
            } catch {
              finish()
            }
          }
          const send = (ctx, eventName) => {
            let sessionID = ""
            try {
              sessionID = ctx?.sessionManager?.getSessionId?.() ?? ""
            } catch {
              return
            }
            if (typeof sessionID !== "string" || sessionID.length === 0) return
            // Relay processes may finish out of order if spawned together.
            // The queue belongs to this Pi process, so separate terminals run independently.
            if (pending.length >= 16) pending.shift()
            pending.push(JSON.stringify({
              hook_event_name: eventName,
              session_id: sessionID,
              cwd: process.cwd(),
              tty: controllingTTY || undefined,
              timestamp: new Date().toISOString(),
            }))
            drain()
          }

          // Long agent runs can stay inside one loop for many minutes. Turn and
          // tool boundaries are official liveness signals; throttle them so the
          // relay sees at most one working heartbeat every 30 seconds.
          const sendLiveness = (ctx, eventName) => {
            const now = Date.now()
            if (now - lastLivenessSentAt < 30000) return
            lastLivenessSentAt = now
            send(ctx, eventName)
          }

          const stopHeartbeat = () => {
            clearInterval(heartbeat)
            heartbeat = undefined
          }
          pi.on("agent_start", async (_event, ctx) => {
            stopHeartbeat()
            lastRunFailed = false
            lastLivenessSentAt = Date.now()
            send(ctx, "AgentStart")
            // Streaming a single answer can outlast the stale-signal window
            // without crossing any turn or tool boundary.
            heartbeat = setInterval(() => sendLiveness(ctx, "AgentHeartbeat"), 30000)
            heartbeat.unref()
          })
          pi.on("turn_start", async (_event, ctx) => sendLiveness(ctx, "TurnStart"))
          pi.on("tool_execution_start", async (_event, ctx) => sendLiveness(ctx, "ToolExecutionStart"))
          pi.on("agent_end", async (event, _ctx) => {
            const messages = Array.isArray(event?.messages) ? event.messages : []
            const assistant = [...messages].reverse().find((message) => message?.role === "assistant")
            lastRunFailed = assistant?.stopReason === "error" || assistant?.stopReason === "aborted"
          })
          pi.on("agent_settled", async (_event, ctx) => {
            stopHeartbeat()
            send(ctx, lastRunFailed ? "AgentFailed" : "AgentSettled")
            lastRunFailed = false
          })
          pi.on("session_shutdown", async (_event, ctx) => {
            stopHeartbeat()
            send(ctx, "SessionShutdown")
          })
        }
        """
    }

    private static func javaScriptStringLiteral(_ value: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        guard let data = try? encoder.encode(value) else { return "\"\"" }
        return String(decoding: data, as: UTF8.self)
    }
}

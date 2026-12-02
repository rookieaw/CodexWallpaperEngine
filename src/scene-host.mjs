import { createReadStream, lstatSync, readFileSync, statSync } from "node:fs";
import path from "node:path";
import { setTimeout as delay } from "node:timers/promises";

const stagingId = "codex-live-background-scene-staging";
const frameHTML = `<!doctype html><meta charset="utf-8">
  <meta http-equiv="Content-Security-Policy" content="default-src 'none'; connect-src blob: data:;
    style-src 'unsafe-inline'; img-src blob: data:; media-src blob: data:; font-src blob: data:;
    worker-src blob:; script-src blob: 'unsafe-eval'; form-action 'none'; base-uri 'none'">
  <style>html,body,#scene{margin:0;width:100%;height:100%;overflow:hidden}</style><div id="scene"></div>`;

export async function mountScene(client, assetPath) {
  if (path.extname(assetPath).toLowerCase() !== ".pkg" || !statSync(assetPath).isFile()) {
    throw new Error("请选择 Wallpaper Engine 的场景包（.pkg）");
  }
  const engine = readFileSync(new URL("./webwallgl.global.min.js", import.meta.url), "utf8");
  const manifest = path.join(path.dirname(assetPath), "project.json");
  let project = {};
  try {
    if (lstatSync(manifest).isFile()) project = JSON.parse(readFileSync(manifest, "utf8"));
  } catch { /* The package can be loaded without project metadata. */ }

  const url = await client.evaluate(`(${stageFrame.toString()})(${JSON.stringify(stagingId)}, ${JSON.stringify(frameHTML)})`);
  try {
    // The sandboxed frame has its own renderer target. Attach only to the blob URL we created.
    let frameTarget;
    for (let attempt = 0; attempt < 30 && !frameTarget; attempt++) {
      const { targetInfos } = await client.command("Target.getTargets");
      frameTarget = targetInfos.find(target => target.type === "iframe" && target.url === url);
      if (!frameTarget) await delay(50);
    }
    if (!frameTarget) throw new Error("无法连接场景渲染页");
    const { sessionId } = await client.command("Target.attachToTarget", { targetId: frameTarget.targetId, flatten: true });
    try {
      const scopedEvaluate = (expression) => client.evaluate(expression, sessionId);
      if (!await scopedEvaluate(`self.origin === "null" && !!document.getElementById("scene")`)) {
        throw new Error("场景渲染页未在隔离环境中加载");
      }
      await scopedEvaluate(`${engine}\n;globalThis.codexSceneParts = []; true`);
      for await (const chunk of createReadStream(assetPath, { highWaterMark: 384 * 1024 })) {
        await scopedEvaluate(`codexSceneParts.push(Uint8Array.from(atob(${JSON.stringify(chunk.toString("base64"))}), c => c.charCodeAt(0)))`);
      }
      return await scopedEvaluate(`(${renderScene.toString()})(${JSON.stringify(project)})`);
    } finally {
      await client.command("Target.detachFromTarget", { sessionId }).catch(() => {});
    }
  } finally {
    await client.evaluate(`URL.revokeObjectURL(${JSON.stringify(url)})`).catch(() => {});
  }
}

export async function discardSceneStage(client) {
  await client.evaluate(`document.getElementById(${JSON.stringify(stagingId)})?.remove()`);
}

function stageFrame(id, html) {
  document.getElementById(id)?.remove();
  const background = document.createElement("div");
  background.id = id;
  background.style.cssText = "position:fixed;inset:0;opacity:0;overflow:hidden;pointer-events:none";
  background.ariaHidden = "true";
  const frame = document.createElement("iframe");
  frame.setAttribute("sandbox", "allow-scripts");
  frame.setAttribute("inert", "");
  frame.tabIndex = -1;
  frame.style.cssText = "display:block;width:100%;height:100%;border:0";
  const url = URL.createObjectURL(new Blob([html], { type: "text/html" }));
  frame.src = url;
  background.append(frame);
  document.body.prepend(background);
  return url;
}

async function renderScene(project) {
  const { createScene, fileSource } = globalThis.WebWallGL;
  const pkg = new File(globalThis.codexSceneParts, "scene.pkg");
  delete globalThis.codexSceneParts;
  // In this sandbox the CacheStorage getter throws. Let WebWallGL use its memory cache.
  Object.defineProperty(globalThis, "caches", { value: undefined });
  const scene = createScene(document.getElementById("scene"), { fit: "cover", fps: 30, volume: 0, renderDpr: 1 });
  let timeout;
  try {
    await Promise.race([
      scene.load(fileSource(pkg, project)),
      new Promise((_, reject) => { timeout = setTimeout(() => reject(new Error("场景渲染超时，请尝试其他壁纸")), 20000); }),
    ]);
    const canvas = scene.canvas;
    if (!canvas?.width || !canvas.height) throw new Error("WebWallGL 没有生成画面");
    const updatePlayback = () => document.hidden ? scene.pause() : scene.resume();
    document.addEventListener("visibilitychange", updatePlayback);
    window.addEventListener("pagehide", () => scene.release(), { once: true });
    updatePlayback();
    return { width: canvas.width, height: canvas.height };
  } catch (error) {
    scene.release();
    throw error;
  } finally {
    clearTimeout(timeout);
  }
}

export { stagingId };

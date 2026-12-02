import AppKit
import WebKit

// An offline fixture of Codex's home and thread surface ownership, without app data.
final class ComposerSurfaceProbe: NSObject, WKNavigationDelegate {
    let webView: WKWebView
    let css: String
    let setTransparencyRenderer: String
    let screenshot: String?

    init(project: String, screenshot: String?) throws {
        let source = try String(contentsOfFile: project + "/src/helper.mjs", encoding: .utf8)
        let presetCSS = try String(contentsOfFile: project + "/src/appearance-presets/preset-1.css", encoding: .utf8)
        let start = source.range(of: "const sharedCSS = `")!.upperBound
        let end = source.range(of: "\n`;", range: start..<source.endIndex)!.lowerBound
        css = String(source[start..<end]) + "\n" + presetCSS
        let rendererStart = source.range(of: "function setTransparencyRenderer(")!.lowerBound
        let rendererEnd = source.range(of: "\nfunction installThemeAndSurface(", range: rendererStart..<source.endIndex)!.lowerBound
        setTransparencyRenderer = String(source[rendererStart..<rendererEnd])
        precondition(!css.contains("${"), "Fixture expects a literal shared stylesheet")
        self.screenshot = screenshot
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 820, height: 440), configuration: configuration)
        super.init()
        webView.navigationDelegate = self
    }

    func start() {
        webView.loadHTMLString("""
        <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
        <style>
          html { --codex-composer-alpha:.70; --codex-composer-blur:7px;
            --color-background-user-message:color-mix(in oklab,#fff 5%,transparent); }
          body { margin:0; font:18px system-ui; color:white;
            background:linear-gradient(120deg,#135f68,#1c203d); }
          #root { padding:40px; }
          #codex-live-background > :is(img,video) { position:absolute; }
          .bg-user-message, #assistant-message { background-color:var(--color-background-user-message); border-radius:22px; }
          [data-app-shell-frame] { background:linear-gradient(#4448,#4448), #606060cc; }
          [data-app-shell-surface-backing], [data-app-shell-main-surface] { background:#40404066; }
          [data-codex-history-swipe-page], [class*="edgeScroll-"] { clip-path:inset(0px); }
          aside.app-shell-left-panel::after { content:''; background:inherit; pointer-events:none; }
          #composer { position:relative; display:flex; flex-direction:column;
            --composer-layout-surface-background:rgb(50,50,50);
            --composer-layout-surface-backdrop-filter:none; }
          #composer:not([data-composer-utility-bar-variant=home]),
          #composer[data-composer-utility-bar-variant=home] ._ComposerLayoutBody_fixture {
            background-color:var(--composer-layout-surface-fill,var(--composer-layout-surface-background));
            -webkit-backdrop-filter:var(--composer-layout-surface-backdrop-filter);
            backdrop-filter:var(--composer-layout-surface-backdrop-filter);
            border-radius:28px;
          }
          .utility { height:44px; margin:0 18px -7px; padding:12px 20px;
            border-radius:24px 24px 0 0; background:#252525; box-sizing:border-box; }
          ._ComposerLayoutBody_fixture { height:150px; position:relative; padding:20px; box-sizing:border-box; }
          button { position:absolute; right:16px; bottom:16px; border:0; border-radius:20px; padding:8px 18px; }
          button.text-tertiary { right:80px; color:rgb(100,100,100); }
          .ProseMirror { color:rgb(245,245,245); caret-color:white; }
          .ProseMirror [data-placeholder]::before { content:attr(data-placeholder); color:white; }
        </style>
        <div id="codex-live-background"><div style="position:absolute;inset:0;background:linear-gradient(120deg,#135f68,#1c203d)"></div>
          <img id="codex-live-background-image" alt=""><video id="codex-live-background-video"></video>
        </div>
        <div id="root"><div data-app-shell-frame><aside class="app-shell-left-panel"></aside>
          <div data-app-shell-surface-backing></div><main data-app-shell-main-surface data-codex-history-swipe-page>
          <div class="edgeScroll-fixture"><div data-mcp-app-scroll-host>
            <div id="user-message" class="bg-user-message" data-user-message-bubble>User message</div>
            <div id="assistant-message">Assistant message</div>
          </div></div>
          <div id="unrelated-clip" class="edgeScroll-unrelated"></div>
          <section id="composer" class="_ComposerLayoutRoot_fixture" data-composer-utility-bar-variant="home">
            <header class="utility">Project · This computer</header>
            <div class="_ComposerLayoutBody_fixture">
              <div class="ProseMirror" contenteditable="true"><p data-placeholder="Type a message">Test input</p></div>
              <button data-composer-navigation-target class="text-tertiary">Options</button><button class="bg-composer-primary">Send</button>
            </div>
          </section>
          </main>
        </div></div>
        """, baseURL: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        do {
            let payload = String(data: try JSONSerialization.data(withJSONObject: ["css": css]), encoding: .utf8)!
            let script = """
            (() => {
              try {
              const assert = (ok, message) => { if (!ok) throw Error(message); };
              const geometry = () => [...document.querySelectorAll('#composer, .utility, ._ComposerLayoutBody_fixture, button, #user-message, #assistant-message')]
                .map(node => { const r=node.getBoundingClientRect(); return [r.x,r.y,r.width,r.height]; });
              const before = JSON.stringify(geometry());
              let userMessage = document.getElementById('user-message');
              const assistantMessage = document.getElementById('assistant-message');
              const nativeBubbleColor = getComputedStyle(userMessage).backgroundColor;
              const style = document.createElement('style');
              style.textContent = (\(payload)).css;
              document.head.append(style);
              const reference = document.createElement('i'); document.body.append(reference);
              const resolveColor = color => {
                reference.style.backgroundColor = color;
                return getComputedStyle(reference).backgroundColor;
              };
              const expectedColor = amount => resolveColor(`rgba(11,17,34,${amount})`);
              const composerGlass = resolveColor('rgb(226 237 255 / .17)');
              const bubbleGlass = resolveColor('rgb(235 241 255 / .10)');
              const filter = node => getComputedStyle(node).getPropertyValue('backdrop-filter') ||
                getComputedStyle(node).getPropertyValue('-webkit-backdrop-filter');
              for (const home of [true,false,true]) {
                const composer = document.getElementById('composer');
                if (home) composer.dataset.composerUtilityBarVariant='home';
                else composer.removeAttribute('data-composer-utility-bar-variant');
                for (const amount of [.84,.47]) {
                  document.documentElement.style.setProperty('--codex-composer-alpha', amount);
                  for (const blur of ['7px','0px']) {
                    document.documentElement.style.setProperty('--codex-composer-blur', blur);
                    const surface = home ? composer.querySelector('._ComposerLayoutBody_fixture') : composer;
                    if (home) {
                      assert(getComputedStyle(composer).backgroundColor === 'rgba(0, 0, 0, 0)', 'Home wrapper paints a rectangular background');
                      assert(filter(composer) === 'none', 'Home wrapper must not paint a second blur layer');
                    }
                    assert(getComputedStyle(surface).backgroundColor === expectedColor(amount), 'Rounded surface must follow composer transparency');
                    assert(filter(surface).includes(`blur(${blur})`), 'Blur belongs on the actual surface');
                    assert(getComputedStyle(surface).borderTopLeftRadius === '28px', 'Native rounded corners must remain unchanged');
                    assert(JSON.stringify(geometry()) === before, 'Surface styles must not change geometry or control positions');
                  }
                }
              }
              const old = document.getElementById('composer'); old.replaceWith(old.cloneNode(true));
              const fresh = document.getElementById('composer');
              assert(getComputedStyle(fresh).backgroundColor === 'rgba(0, 0, 0, 0)', 'Newly created home composers must stay clear');
              assert(getComputedStyle(fresh.querySelector('._ComposerLayoutBody_fixture')).backgroundColor === expectedColor(.47), 'New composers must inherit surface styling without reapplying');
              const sidebar = getComputedStyle(document.querySelector('aside'), '::after');
              assert(sidebar.backgroundColor === 'rgba(0, 0, 0, 0)' && sidebar.pointerEvents === 'none', 'Sidebar decoration regression');
              const setTransparencyRenderer = (\(setTransparencyRenderer));
              const transparent = 'rgba(0, 0, 0, 0)';
              const frame = document.querySelector('[data-app-shell-frame]');
              const surfaces = document.querySelectorAll('[data-app-shell-frame], [data-app-shell-surface-backing], [data-app-shell-main-surface]');
              const background = document.getElementById('codex-live-background');
              const media = background.querySelectorAll('img, video');
              const sidebarPanel = document.querySelector('aside');
              const composerBody = fresh.querySelector('._ComposerLayoutBody_fixture');
              const editor = fresh.querySelector('.ProseMirror');
              const placeholder = editor.querySelector('[data-placeholder]');
              const auxiliaryButton = fresh.querySelector('button.text-tertiary');
              const sendButton = fresh.querySelector('button.bg-composer-primary');
              const editorColor = getComputedStyle(editor).color;
              const sendColor = getComputedStyle(sendButton).color;
              const scrollHost = userMessage.closest('[data-mcp-app-scroll-host]');
              const clipOwners = [scrollHost.parentElement, scrollHost.closest('main')];
              const nativeOverscroll = getComputedStyle(scrollHost).overscrollBehaviorY;
              fresh.classList.remove('_ComposerLayoutRoot_fixture');
              fresh.dataset.composerLayout = 'multiline';
              let previousSidebar;
              for (const amount of [.10, 1]) {
                setTransparencyRenderer(amount, true);
                for (const surface of surfaces) {
                  const state = getComputedStyle(surface);
                  assert(state.backgroundColor === transparent && state.backgroundImage === 'none', 'Clear mode must remove full-window tint and gradients');
                  assert(filter(surface) === 'none', 'Clear mode must remove full-window blur');
                  assert(state.filter === 'none', 'Foreground must not be dimmed with the wallpaper');
                }
                assert(getComputedStyle(background).filter === 'brightness(0.68)', 'Clear mode must dim only the wallpaper');
                assert(getComputedStyle(background, '::after').content === 'none', 'Clear mode must remove the wallpaper shade');
                assert([...media].every(node => getComputedStyle(node).filter === 'none'), 'Media must not add a second filter');
                assert(filter(sidebarPanel) === 'none', 'Sidebar must remain sharp');
                assert(getComputedStyle(fresh).backgroundColor === transparent && filter(fresh) === 'none', 'Clear mode must preserve the transparent home wrapper');
                assert(filter(composerBody).includes('blur(9px)'), 'Home input must use 9px glass blur');
                const sidebarAlpha = Number(document.documentElement.style.getPropertyValue('--codex-sidebar-alpha'));
                assert(getComputedStyle(composerBody).backgroundColor === composerGlass, 'Home input must use the 17% light glass tint');
                assert(getComputedStyle(userMessage).backgroundColor === bubbleGlass, 'User bubble must use the 10% light glass tint');
                assert(filter(userMessage).includes('blur(9px)'), 'User bubble must render 9px blur on its own surface');
                assert(getComputedStyle(userMessage).borderTopLeftRadius === '22px', 'User bubble must retain its native shape');
                assert(getComputedStyle(assistantMessage).backgroundColor === nativeBubbleColor, 'Assistant messages must keep their original styles');
                assert(clipOwners.every(node => getComputedStyle(node).clipPath === 'none'), 'The bubble backdrop must not be cut off by the conversation clip paths');
                assert(getComputedStyle(document.getElementById('unrelated-clip')).clipPath !== 'none', 'Unrelated clipping must be preserved');
                assert(getComputedStyle(scrollHost).overscrollBehaviorY === nativeOverscroll, 'Conversation overscroll must remain native');
                if (previousSidebar !== undefined) {
                  assert(sidebarAlpha < previousSidebar, 'Transparency updates must still control the sidebar tint');
                }
                previousSidebar = sidebarAlpha;
              }
              fresh.dataset.composerUtilityBarVariant = 'default';
              assert(getComputedStyle(fresh).backgroundColor === composerGlass, 'Thread input must use the 17% light glass tint');
              assert(filter(fresh).includes('blur(9px)'), 'Thread input must use 9px glass blur');
              assert(getComputedStyle(fresh).boxShadow !== 'none' && getComputedStyle(userMessage).boxShadow !== 'none', 'Glass surfaces must retain their subtle inset edges');
              assert(getComputedStyle(editor).caretColor === 'rgb(56, 187, 245)', 'The preset must color the caret');
              assert(getComputedStyle(placeholder, '::before').color === resolveColor('color-mix(in srgb, #38bbf5 86%, transparent)'), 'The preset must color placeholder text');
              assert(getComputedStyle(auxiliaryButton).color === 'rgb(56, 187, 245)', 'The preset must color neutral controls');
              assert(getComputedStyle(editor).color === editorColor && getComputedStyle(sendButton).color === sendColor, 'The preset must preserve message text and send color');
              const freshMessage = userMessage.cloneNode(true);
              userMessage.replaceWith(freshMessage);
              userMessage = freshMessage;
              setTransparencyRenderer(1, true, .64);
              assert(getComputedStyle(background).filter === 'brightness(0.64)', 'Brightness changes must reach the wallpaper');
              assert(getComputedStyle(fresh).backgroundColor === composerGlass, 'Brightness must not change panel opacity');
              assert(getComputedStyle(userMessage).backgroundColor === bubbleGlass && filter(userMessage).includes('blur(9px)'), 'New user bubbles must retain their glass style when wallpaper brightness changes');
              setTransparencyRenderer(.70, true);
              assert(getComputedStyle(background).filter === 'brightness(0.64)', 'Transparency updates without brightness must preserve it');
              setTransparencyRenderer(.70, true, .10);
              assert(getComputedStyle(background).filter === 'brightness(0.3)', 'Brightness must clamp at the lower limit');
              setTransparencyRenderer(.70, true, 1.10);
              assert(getComputedStyle(background).filter === 'brightness(1)', 'Brightness must clamp at the upper limit');
              setTransparencyRenderer(.70, true, .64);
              setTransparencyRenderer(.70, false);
              assert(getComputedStyle(frame).backgroundImage !== 'none', 'Switching back must restore the native frame');
              assert(getComputedStyle(background).filter === 'none', 'Linked mode must not inherit clear-mode dimming');
              assert(getComputedStyle(background, '::after').content !== 'none', 'Linked mode must restore the wallpaper shade');
              assert([...media].every(node => getComputedStyle(node).filter !== 'none'), 'Linked mode must restore the media filter');
              assert(getComputedStyle(userMessage).backgroundColor === nativeBubbleColor && filter(userMessage) === 'none', 'Linked mode must keep the native bubble style');
              assert(clipOwners.every(node => getComputedStyle(node).clipPath !== 'none'), 'Linked mode must restore conversation clipping');
              setTransparencyRenderer(.70, true);
              assert(getComputedStyle(background).filter === 'brightness(0.64)', 'Reopening clear mode must restore brightness');
              assert(JSON.stringify(geometry()) === before, 'Switching clarity modes must preserve layout');
              style.remove();
              assert(getComputedStyle(userMessage).backgroundColor === nativeBubbleColor, 'Removing the wallpaper stylesheet must restore the native bubble');
              assert(getComputedStyle(auxiliaryButton).color === 'rgb(100, 100, 100)', 'Removing the preset must restore the native neutral control color');
              reference.remove();
              return {passed:true,homeAndThread:true,routeChanges:true,freshComposer:true,geometryUnchanged:true,sidebarPreserved:true,clearBackdrop:true,linkedModeRestored:true,lightGlass:true,nativeOverscroll:true,composerAccent:true};
              } catch (error) { return {passed:false,error:String(error.message || error)}; }
            })()
            """
            webView.evaluateJavaScript(script) { result, error in
                if let error { self.fail(error.localizedDescription); return }
                guard let value = result, let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) else {
                    self.fail("Missing fixture result"); return
                }
                print(String(data: data, encoding: .utf8)!)
                guard (value as? [String: Any])?["passed"] as? Bool == true else {
                    self.fail((value as? [String: Any])?["error"] as? String ?? "Fixture assertions failed"); return
                }
                guard let screenshot = self.screenshot else { exit(0) }
                self.webView.takeSnapshot(with: nil) { image, error in
                    guard let tiff = image?.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
                          let png = bitmap.representation(using: .png, properties: [:]) else {
                        self.fail(error?.localizedDescription ?? "Snapshot unavailable"); return
                    }
                    do { try png.write(to: URL(fileURLWithPath: screenshot)); exit(0) }
                    catch { self.fail(error.localizedDescription) }
                }
            }
        } catch { fail(error.localizedDescription) }
    }

    func fail(_ message: String) { fputs("FAIL: \(message)\n", stderr); exit(1) }
}

let application = NSApplication.shared
application.setActivationPolicy(.prohibited)
do {
    let args = CommandLine.arguments
    let probe = try ComposerSurfaceProbe(project: args.count > 1 ? args[1] : FileManager.default.currentDirectoryPath,
                                         screenshot: args.count > 2 ? args[2] : nil)
    probe.start()
    DispatchQueue.main.asyncAfter(deadline: .now() + 25) { probe.fail("WebKit fixture timed out") }
    application.run()
    withExtendedLifetime(probe) {}
} catch { fputs("FAIL: \(error)\n", stderr); exit(1) }

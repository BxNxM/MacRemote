import Foundation
import JavaScriptCore
import Testing

/// Runs the real page scripts with a fake browser around it.
struct WebPageTests {
    private let code = String(repeating: "ab", count: 16)

    @Test func aPairedPhoneIsNotAskedToScanAgain() throws {
        let page = try load(hash: "#" + code)
        page.evaluateScript("var first = new WebSocket('wss://mac'); first.fire('open'); first.fire('close')")
        #expect(text(page, "first.protocols[2]") == "code." + code)
        #expect(text(page, "first.protocols[1]") == "key." + text(page, "saved.deviceKey"))
        #expect(text(page, "messages.length") == "0")

        page.evaluateScript("var second = new WebSocket('wss://mac'); second.fire('close')")
        #expect(text(page, "second.protocols[1]") == text(page, "first.protocols[1]"))
        #expect(text(page, "second.protocols.length") == "2")  // the code is sent only once
        #expect(text(page, "messages[0]").hasPrefix("Could not connect."))
    }

    @Test func aDeadCodeSavesNothing() throws {
        let page = try load(hash: "#" + code)
        page.evaluateScript("new WebSocket('wss://mac').fire('close')")
        #expect(text(page, "messages[0]").hasPrefix("This code no longer works."))
        #expect(text(page, "Object.keys(saved).length") == "0")
    }

    @Test func aNewPhoneWithoutACodeDoesNotConnect() throws {
        let page = try load(hash: "")
        #expect(text(page, "settings") == "null")
        #expect(text(page, "messages[0]").contains("Add a Device"))
    }

    @Test func startsWithAFixedAddressAndAVisiblePointer() throws {
        let page = try load(hash: "#" + code)
        #expect(text(page, "settings.defaults.show_dot") == "true")
        #expect(text(page, "JSON.stringify(settings.mandatory)")
            == #"{"host":"","port":0,"path":"ws","encrypt":true}"#)
    }

    @Test func theToolbarHasMacKeys() throws {
        let page = try load(hash: "#" + code)
        page.evaluateScript("UI.sendKey(0xffe9, 'AltLeft', true); UI.sendKey(0xffeb, 'MetaLeft', true)")
        #expect(text(page, "JSON.stringify(keys)") == #"[[65511,"AltLeft",true],[65515,"MetaLeft",true]]"#)

        let html = try String(contentsOf: Self.web.appending(path: "index.html"), encoding: .utf8)
        #expect(html.contains("⌘") && html.contains("⌥") && !html.contains("Windows"))
    }

    @Test func threeFingerSwipesPressMacShortcuts() throws {
        for (x, y, arrow) in [(-80, 5, "ArrowRight"), (80, 5, "ArrowLeft"), (5, -80, "ArrowUp"), (5, 80, "ArrowDown")] {
            let page = try load("arrows.js")
            page.evaluateScript("touch('touchstart', 3, 0, 0, 0); touch('touchmove', 3, \(x), \(y), 50)")
            page.evaluateScript("touch('touchmove', 3, \(x * 2), \(y * 2), 80)")  // still the same swipe
            #expect(text(page, "keys.map((key) => key[1] + (key[2] ?? '')).join()")
                == "ControlLefttrue,\(arrow),ControlLeftfalse")
        }
    }

    @Test func otherTouchesPressNoKeys() throws {
        let page = try load("arrows.js")
        for fingers in [1, 2, 4] {
            page.evaluateScript("touch('touchstart', \(fingers), 0, 0, 0); touch('touchmove', \(fingers), 200, 0, 50)")
        }
        // Three fingers that hardly move, and a third finger that joins late.
        page.evaluateScript("touch('touchstart', 3, 0, 0, 0); touch('touchmove', 3, 20, 0, 50); touch('touchend', 0, 0, 0, 60)")
        page.evaluateScript("touch('touchstart', 1, 0, 0, 0); touch('touchstart', 3, 0, 0, 900, 1); touch('touchmove', 3, 200, 0, 950)")
        #expect(text(page, "keys.length") == "0")
    }

    private static let web = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../Web")

    private func text(_ page: JSContext, _ script: String) -> String {
        page.evaluateScript(script)?.toString() ?? ""
    }

    private func load(_ file: String = "main.js", hash: String = "") throws -> JSContext {
        let script = try String(contentsOf: Self.web.appending(path: file), encoding: .utf8)
            .replacing(#/(?m)^import .*$/#, with: "")  // the fake browser provides these

        let page = try #require(JSContext())
        page.evaluateScript(Self.browser)
        page.evaluateScript("location.hash = '\(hash)'")
        page.evaluateScript(script)
        #expect(page.exception == nil, "\(page.exception?.toString() ?? "")")
        return page
    }

    private static let browser = """
    var window = globalThis, saved = {}, messages = [], keys = [], settings = null;
    var UI = { start(options) { settings = options.settings; }, sendKey(...key) { keys.push(key); },
               rfb: { sendKey(...key) { keys.push(key); } } };
    var location = { hash: "", reload() {} };
    var history = { replaceState() {} };
    var localStorage = { getItem: (key) => saved[key] ?? null, setItem: (key, value) => { saved[key] = value; } };
    var crypto = { getRandomValues: (bytes) => bytes.fill(7) };
    var listeners = {};
    function touch(name, count, x, y, timeStamp, changed = count) {
        const touches = Array.from({ length: count }, (_, i) => ({ clientX: x + i * 40, clientY: y }));
        listeners[name]({ touches, changedTouches: touches.slice(0, changed), timeStamp });
    }
    var document = {
        querySelectorAll: () => [],
        getElementById: () => ({ addEventListener: (name, listener) => { listeners[name] = listener; } }),
        createElement: () => ({ children: [], append(...items) { this.children.push(...items); } }),
        body: { append: (message) => { messages.push(message.children[0].textContent); } },
        documentElement: { classList: { remove() {} } },
    };
    function addEventListener() {}
    window.WebSocket = class {
        constructor(url, protocols) { this.protocols = protocols; this.listeners = {}; }
        addEventListener(name, listener) { this.listeners[name] = listener; }
        fire(name) { this.listeners[name](); }
    };
    """
}

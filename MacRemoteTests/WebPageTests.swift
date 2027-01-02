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
        #expect(text(page, "dialog.id") == "unavailable")
    }

    @Test func aSavedPhoneReconnectsWithTheAddressAlone() throws {
        let page = try load(savedKey: "phone")
        page.evaluateScript("var socket = new WebSocket('wss://mac')")
        #expect(text(page, "settings.defaults.autoconnect") == "true")
        #expect(text(page, "settings.mandatory.resize") == "scale")
        #expect(text(page, "socket.protocols.join()") == "binary,key.phone")
    }

    @Test(arguments: [true, false])
    func desktopMacOffersLinkPairingAndUsesHardwareKeyboard(standalone: Bool) throws {
        let page = try load(standalone: standalone, macTouchPoints: 0)
        #expect(text(page, "elements.noVNC_mobile_buttons.hidden") == "true")
        #expect(text(page, "elements.pair_device.hidden") == "false")
        page.evaluateScript("""
            location.origin = "https://mac.local:8443";
            history.replaceState = (_, title, path) => location.hash = path.slice(1);
            elements.pair_link.value = location.origin + "/#\(code)";
            elements.pair_device.onsubmit({ preventDefault() {} });
            """)
        #expect(text(page, "location.hash") == "#" + code)
        let paired = try load(hash: "#" + code, standalone: standalone, macTouchPoints: 0)
        paired.evaluateScript("var first = new WebSocket('wss://mac'); first.fire('open')")
        let key = text(paired, "saved.deviceKey")
        let reopened = try load(savedKey: key, standalone: standalone, macTouchPoints: 0)
        let suffix = standalone ? ",home-screen,mac-desktop" : ",mac-desktop"
        #expect(text(reopened, "new WebSocket('wss://mac').protocols.join()") == "binary,key." + key + suffix)
    }

    @Test func desktopUserAgentOnIPadKeepsTouchControls() throws {
        let page = try load(savedKey: "tablet", macTouchPoints: 5)
        #expect(text(page, "!!elements.noVNC_mobile_buttons?.hidden") == "false")
        #expect(text(page, "new WebSocket('wss://mac').protocols.join()") == "binary,key.tablet")
    }

    @Test func homeScreenPairsOnceAndReusesItsOwnDeviceKey() throws {
        let page = try load(hash: "#" + code, standalone: true)
        page.evaluateScript("var first = new WebSocket('wss://mac'); first.fire('open')")
        #expect(text(page, "first.protocols[2]") == "code." + code)
        let key = text(page, "saved.deviceKey")
        let reopened = try load(savedKey: key, standalone: true)
        #expect(text(reopened, "new WebSocket('wss://mac').protocols.join()") == "binary,key." + key + ",home-screen")
    }

    @Test func homeScreenPairingOnlyAcceptsThisMac() throws {
        let page = try load()
        page.evaluateScript("location.origin = 'https://mac.local:8443'")
        #expect(text(page, "pairingCode(' https://Mac.local:8443/#\(code) ')") == code)
        for link in ["https://other.local:8443/#" + code, "https://mac.local/#" + code,
                     "https://mac.local:8443/#bad", "https://mac.local:8443/#" + code + "#other"] {
            #expect(text(page, "pairingCode('\(link)')") == "null")
        }
    }

    @Test func homeScreenLaunchUsesTheCleanRootAndBundledIcon() throws {
        let manifest = try Data(contentsOf: Self.web.appending(path: "manifest.webmanifest"))
        let fields = try #require(try JSONSerialization.jsonObject(with: manifest) as? [String: Any])
        #expect(fields["start_url"] as? String == "/")
        #expect(fields["display"] as? String == "standalone")
        let icons = try #require(fields["icons"] as? [[String: String]])
        let icon = try #require(icons.first?["src"])
        #expect(icon == "/macremote.png")
        #expect(FileManager.default.fileExists(atPath: Self.web.appending(path: String(icon.dropFirst())).path))
    }

    @Test func successfulReconnectDismissesTheOfflineScreen() throws {
        let page = try load(savedKey: "phone", standalone: true)
        page.evaluateScript("new WebSocket('wss://mac').fire('close')")
        #expect(page.exception == nil)
        #expect(text(page, "dialog.id") == "unavailable")
        page.evaluateScript("new WebSocket('wss://mac').fire('open')")
        #expect(page.exception == nil)
        #expect(text(page, "dialog === null") == "true")
    }

    @Test func unavailableMacRetriesWhenTheWebAppReturns() throws {
        let page = try load(savedKey: "phone", standalone: true)
        page.evaluateScript("""
            reachable = false;
            const socket = new WebSocket('wss://mac');
            socket.fire('open');
            UI.connected = true;
            socket.fire('close');
            """)
        #expect(text(page, "dialog.id") == "unavailable")
        #expect(text(page, "dialog.children.length") == "0")
        page.evaluateScript("dialog.querySelector('button').click()")
        #expect(text(page, "dialog.querySelector('button').textContent") == "Try Again")
        #expect(text(page, "attempts") == "0")
        page.evaluateScript("reachable = true; listeners.visibilitychange()")
        #expect(text(page, "attempts") == "1")
        #expect(text(page, "saved.deviceKey") == "phone")
        #expect(text(page, "dialog === null") == "true")
    }

    @Test func intentionalDisconnectAndRejectedLoginKeepTheirOwnUI() throws {
        let page = try load(savedKey: "phone")
        page.evaluateScript("UI.disconnectFinished({ detail: { clean: true } })")
        #expect(text(page, "!!dialog") == "false")
        page.evaluateScript("UI.securityFailed({}); UI.disconnectFinished({ detail: { clean: false } })")
        #expect(text(page, "!!dialog") == "false")
    }

    @Test func anEndedSessionDoesNotReclaimTheMacOnResume() throws {
        let page = try load(savedKey: "phone", standalone: true)
        page.evaluateScript("""
            const socket = new WebSocket('wss://mac');
            socket.fire('open');
            UI.connected = true;
            socket.fire('close');
            """)
        page.evaluateScript("listeners.visibilitychange()")
        #expect(text(page, "attempts") == "0")
        page.evaluateScript("dialog.querySelector('button').click()")
        #expect(text(page, "attempts") == "1")
    }

    @Test func offlinePairingKeepsTheOriginalCodeForRetry() throws {
        let page = try load(hash: "#" + code, standalone: true)
        page.evaluateScript("reachable = false; new WebSocket('wss://mac').fire('close')")
        #expect(text(page, "dialog.id") == "unavailable")
        #expect(text(page, "messages.length") == "0")
        #expect(text(page, "new WebSocket('wss://mac').protocols[2]") == "code." + code)
        #expect(text(page, "Object.keys(saved).length") == "0")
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
            == #"{"host":"","port":0,"path":"ws","encrypt":true,"resize":"scale","view_clip":false}"#)
    }

    @Test func streamCountsCompletedVisibleUpdatesAndIgnoresControlTraffic() throws {
        let page = try load("metrics.js")
        page.evaluateScript("""
            var time = 0, performance = { now: () => time };
            var tick, receiveBytes, complete, reports = [];
            function setInterval(fn) { tick = fn; }
            function clearInterval() { tick = null; }
            var connection = {
                readyState: 1, bufferedAmount: 32, send(data) { reports.push(JSON.parse(data).stats); },
                addEventListener(_, fn) { receiveBytes = fn; },
                removeEventListener() { receiveBytes = null; }
            };
            var frame = {
                _viewportLoc: {x:1920, y:0, w:780, h:1688},
                pending: () => true, flush: () => ({ then(fn) { complete = fn; } })
            };
            var client = {
                _display: frame,
                _FBU: { x: 0, y: 0, width: 100, height: 100 },
                _handleDataRect() { return true; },
                _framebufferUpdate() { return true; }
            };
            var original = client._handleDataRect;
            var stop = monitorStream(client, connection);
            receiveBytes({data: {byteLength: 1000}});
            receiveBytes({data: {byteLength: 500}});
            receiveBytes({data: "control"});
            client._handleDataRect(); client._framebufferUpdate();
            client._FBU.x = 1910;
            client._handleDataRect(); client._handleDataRect(); client._framebufferUpdate();
            time = 1000; tick();
            """)
        #expect(text(page, "[reports[0].fps, reports[0].bps].join()") == "0,12000")
        page.evaluateScript("complete(); time = 2000; tick()")
        #expect(text(page, "JSON.stringify(reports[1])") == #"{"fps":1,"bps":0}"#)
        page.evaluateScript("time = 3000; tick(); document.hidden = true; time = 4000; tick()")
        page.evaluateScript("document.hidden = false; connection.bufferedAmount = 8192; time = 5000; tick()")
        #expect(text(page, "[reports.length, reports[2].fps, reports[2].bps].join()") == "3,0,0")
        #expect(text(page, "stop(); !tick && !receiveBytes && client._handleDataRect === original") == "true")
    }

    @Test func laptopRequiresAPartialFoldWithStackedSegments() throws {
        let page = try load("laptop.js")
        page.evaluateScript("""
            var topHalf = { left: 0, top: 0, width: 720, height: 496 };
            var bottomHalf = { ...topHalf, top: 512, height: 488 };
            var stacked = [bottomHalf, topHalf];
            var book = [topHalf, { ...topHalf, left: 720 }];
            """)
        #expect(text(page, "attachLaptop(null)") == "undefined")
        #expect(text(page, "laptopLayout('continuous', stacked)") == "null")
        #expect(text(page, "laptopLayout('folded', undefined)") == "null")
        #expect(text(page, "laptopLayout('folded', [topHalf])") == "null")
        #expect(text(page, "laptopLayout('folded', book)") == "null")
        #expect(text(page, "JSON.stringify(laptopLayout('folded', stacked))")
            == #"{"screen":496,"padTop":512,"padHeight":488}"#)
        #expect(text(page, "JSON.stringify(laptopLayout('folded', stacked, 700))")
            == #"{"screen":496,"padTop":512,"padHeight":188}"#)
        #expect(text(page, "JSON.stringify(laptopLayout('folded', stacked, 460))")
            == #"{"screen":460,"padTop":512,"padHeight":0}"#)
    }

    @Test func duoHomeScreenKeyboardFitsWithoutFoldAPIs() throws {
        let page = try load("laptop.js")
        page.evaluateScript("""
            function fit(w, h, visible, width = w) {
                return duoKeyboardLayout({ width: w, height: h }, width, h, visible)?.screen;
            }
            """)
        #expect(text(page, "fit(669, 951, 951)") == "475")
        #expect(text(page, "fit(669, 951, 420)") == "420")
        #expect(text(page, "fit(669, 951, 520)") == "475")
        #expect(text(page, "fit(951, 669, 300)") == "undefined")
        #expect(text(page, "fit(669, 951, 420, 385)") == "undefined")
        #expect(text(page, "fit(440, 956, 450)") == "undefined")
        #expect(text(page, "fit(768, 1024, 500)") == "undefined")
        #expect(text(page, "fit(382, 618, 300)") == "undefined")
    }

    @Test func virtualDisplayFitsBothOrientationsAndLimitsLargeRequests() throws {
        let page = try load("display.js")
        #expect(text(page, "JSON.stringify(resolution(390, 844, 2))") == #"{"width":780,"height":1688}"#)
        #expect(text(page, "JSON.stringify(resolution(844, 390, 2))") == #"{"width":1688,"height":780}"#)
        #expect(text(page, "resolution(3840, 2160, 2).width") == "3840")
        #expect(text(page, "resolution(0, 844, 2)") == "null")
    }

    @Test func virtualViewportWaitsForScreenSharingAndTracksItsOrigin() throws {
        let page = try load("display.js")
        page.evaluateScript("""
            var region = { x: 1920, y: 0, width: 780, height: 1688, desktopWidth: 2700, desktopHeight: 1688 };
            var display = {
                width: 1920, height: 1080, _viewportLoc: { x: 0, y: 0 },
                viewportChangeSize(w, h) { this.size = [w, h]; },
                viewportChangePos(x, y) { this._viewportLoc.x += x; this._viewportLoc.y += y; }
            };
            """)
        #expect(text(page, "selectRegion(display, region)") == "false")
        page.evaluateScript("display.width = 2700; display.height = 1688")
        #expect(text(page, "selectRegion(display, region)") == "true")
        #expect(text(page, "display.size.join()") == "780,1688")
        page.evaluateScript("""
            var main = { x: 0, y: 0, width: 1920, height: 1080, desktopWidth: 2700, desktopHeight: 1688 };
            selectRegion(display, main);
            """)
        #expect(text(page, "display.size.join()") == "1920,1080")
        #expect(text(page, "display._viewportLoc.x") == "0")
        #expect(text(page, "selectRegion(display, region); display._viewportLoc.x") == "1920")
    }

    @Test func extendedDisplayMatchesPhoneWindowsAcrossRotationAndFolding() throws {
        let page = try load("display.js")
        page.evaluateScript("""
            function checkViewport(w, h) {
                const { width, height } = resolution(w, h, 2);
                const logical = { x: 1728, y: 0, width, height,
                    desktopWidth: 1728 + width, desktopHeight: Math.max(1117, height) };
                const pixels = { x: 3456, y: 0, width, height,
                    desktopWidth: 3456 + width, desktopHeight: Math.max(2234, height) };
                const frame = { width: pixels.desktopWidth, height: pixels.desktopHeight };
                const viewport = viewportFor(frame, logical, pixels);
                return viewport.x === 3456 && viewport.y === 0 &&
                       viewport.width === 2 * w && viewport.height === 2 * h;
            }
            """)
        // Pro, Pro Max, Duo outer and inner screens, split view and Safari sidebar.
        for (w, h) in [(402, 874), (874, 402), (440, 956), (956, 440),
                       (382, 580), (594, 368), (669, 867), (951, 585), (385, 571), (867, 585)] {
            #expect(text(page, "checkViewport(\(w), \(h))") == "true")
        }
    }

    @Test func dockStrokeReachesTheSelectedScreenAndYieldsToRecentMovement() throws {
        let page = try load("display.js")
        page.evaluateScript("""
            var moves = [];
            var frame = { scale: 0.5, _viewportLoc: { y: 80, w: 1760, h: 3824 } };
            function originalY(y) { return this._viewportLoc.y + Math.floor(y / this.scale); }
            var client = {
                _display: frame,
                _sendMouse(x, y, mask) { moves.push([x, viewportY(frame, y, originalY), mask]); }
            };
            Date.now = () => 1000;
            requestDock(client, 900);
            requestDock(client, undefined);
            requestDock({ ...client, viewOnly: true }, 0);
            requestDock({ ...client, _mouseButtonMask: 1 }, 0);
            requestDock({ ...client, _mouseMoveTimer: 1 }, 0);
            """)
        #expect(text(page, "moves.length") == "0")
        #expect(text(page, "viewportY(frame, 1910, originalY)") == "3900")
        #expect(text(page, "requestDock(client, 0); JSON.stringify(moves)") == "[[440,3880,0],[440,3903,0]]")
        page.evaluateScript("frame._viewportLoc = { y: 0, w: 3024, h: 1954 }; frame.scale = 0.25")
        #expect(text(page, "viewportY(frame, 487, originalY)") == "1953")
    }

    @Test func uniformRetinaScalingIncludesTheViewportOrigin() throws {
        let page = try load("display.js")
        page.evaluateScript("""
            var logical = { x: 1728, y: 40, width: 880, height: 1912, desktopWidth: 2608, desktopHeight: 1952 };
            var rect = viewportFor({width: 5216, height: 3904}, logical);
            """)
        #expect(text(page, "[rect.x, rect.y, rect.width, rect.height].join()") == "3456,80,1760,3824")
        #expect(text(page, "viewportFor({width: 5216, height: 2234}, logical)") == "null")
    }

    @Test func theToolbarHasMacKeys() throws {
        let page = try load(hash: "#" + code)
        page.evaluateScript("UI.sendKey(0xffe9, 'AltLeft', true); UI.sendKey(0xffeb, 'MetaLeft', true)")
        #expect(text(page, "JSON.stringify(keys)") == #"[[65511,"AltLeft",true],[65515,"MetaLeft",true]]"#)

        let html = try String(contentsOf: Self.web.appending(path: "index.html"), encoding: .utf8)
        let panel = try #require(html.components(separatedBy: "id=\"noVNC_modifiers\"").dropFirst().first?
            .components(separatedBy: "</div>").first)
        let labels = panel.matches(of: #/aria-label="([^"]+)"/#).map { String($0.1) }
        #expect(labels == ["Tab", "Enter", "Command", "Option", "Shift", "Control",
                           "Left arrow", "Right arrow", "Up arrow", "Down arrow"])
    }

    @Test func shiftCanBeHeldAcrossEnter() throws {
        let page = try load(savedKey: "phone")
        page.evaluateScript("""
            const shift = document.getElementById("toggle_shift");
            shift.classList = { toggle() { return this.held = !this.held; } };
            shift.setAttribute = (name, value) => shift[name] = value;
            shift.onclick({ currentTarget: shift });
            document.getElementById("send_enter").onclick();
            shift.onclick({ currentTarget: shift });
            """)
        #expect(text(page, "JSON.stringify(keys)") == #"[[65505,"ShiftLeft",true],[65293,"Enter",null],[65505,"ShiftLeft",false]]"#)
        #expect(text(page, "shift['aria-pressed']") == "false")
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

    // The fake Mac screen is 801 x 401, so the pointer starts at 400,200.

    @Test func twoFingerScrollStartsEarlyAndKeepsRightClicks() throws {
        let page = try load("finger.js")
        page.evaluateScript("""
            connect();
            touch("touchstart", 2, 0, 0, 0);
            touch("touchmove", 2, 0, 5, 50);
            touch("touchend", 0, 0, 0, 70);
            """)
        #expect(text(page, "sent.length") == "0")
        #expect(text(page, "gesture('gesturestart', 'twotap', 70)") == "400,200")
        page.evaluateScript("""
            touch("touchstart", 2, 0, 0, 100);
            touch("touchmove", 2, 1, -8, 200);
            """)
        #expect(text(page, "sent.join()") == "wheel:400,200,0,50")
        page.evaluateScript("""
            touch("touchmove", 2, 2, -20, 300);
            touch("touchend", 0, 0, 0, 320);
            """)
        #expect(text(page, "sent.length === 3 && sent.every(e => e === 'wheel:400,200,0,50')") == "true")
        #expect(text(page, "gesture('gesturestart', 'twotap', 330)") == "stopped")
        #expect(text(page, "gesture('gesturemove', 'twodrag', 340)") == "stopped")
    }

    @Test func verticalScrollingIsFasterInBothDirectionsAndKeepsHorizontalSpeed() throws {
        let page = try load("finger.js")
        page.evaluateScript("""
            connect();
            function slowScroll(dx, dy) {
                sent = [];
                touch("touchstart", 2, 0, 0, 0);
                for (let i = 1; i <= 20; i++) touch("touchmove", 2, i * dx, i * dy, i * 40);
                touch("touchend", 0, 0, 0, 810);
                return sent.length;
            }
            """)
        #expect(text(page, "slowScroll(0, -6)") == "19")
        #expect(text(page, "slowScroll(0, 6)") == "19")
        #expect(text(page, "sent.every(e => e === 'wheel:400,200,0,-50')") == "true")
        #expect(text(page, "slowScroll(6, 0)") == "10")
    }

    @Test func staggeredPinchZoomsLocallyWithoutScrollingOrClicking() throws {
        let page = try load("finger.js")
        page.evaluateScript("""
            var frame = {
                clientWidth: 800, clientHeight: 400, scrollLeft: 0, scrollTop: 0,
                classList: { toggle() {}, remove() {} },
                getBoundingClientRect: () => ({left:0, top:0, right:800, bottom:400, width:800, height:400})
            };
            remoteScreen.parentElement = frame;
            var display = UI.rfb._display = { scale: 0.5, autoscale() { this.scale = 0.5; } };
            remoteScreen.getBoundingClientRect = () => ({
                left: -frame.scrollLeft, top: -frame.scrollTop, right: 800, bottom: 400,
                width: 1600 * display.scale, height: 800 * display.scale,
            });
            function setTimeout() { return 1; }
            function clearTimeout() {}
            function movePair(a, b, y) {
                const touches = [a,b].map((clientX, identifier) => ({identifier, clientX, clientY:y}));
                listeners.touchmove({touches, timeStamp:100});
            }
            connect();
            touch("touchstart", 2, 180, 100, 0);
            listeners.touchmove({touches:[{clientX:180,clientY:80},{clientX:220,clientY:100}],timeStamp:20});
            """)
        #expect(text(page, "sent.length") == "0")
        #expect(text(page, "movePair(170,230,100); display.scale") == "0.75")
        #expect(text(page, "[frame.scrollLeft,frame.scrollTop].join()") == "100,50")
        #expect(text(page, "gesture('gesturestart', 'pinch', 110)") == "stopped")
        #expect(text(page, "movePair(50,350,100); display.scale") == "1.5")
        #expect(text(page, "movePair(195,205,100); display.scale") == "0.5")
        #expect(text(page, "movePair(160,240,100); display.scale") == "1")
        page.evaluateScript("""
            touch("touchend", 0, 0, 0, 200);
            for (let t of [300,450]) {
                touch("touchstart", 2, 180, 100, t);
                touch("touchend", 0, 0, 0, t+10);
                gesture("gesturestart", "twotap", t+10);
            }
            """)
        #expect(text(page, "display.scale") == "0.5")
        #expect(text(page, "sent.length") == "0")
    }

    @Test func fastHorizontalScrollGlidesUntilNextTouch() throws {
        let page = try load("finger.js")
        page.evaluateScript("""
            var tick;
            function requestAnimationFrame(fn) { tick = fn; return 1; }
            function cancelAnimationFrame() { tick = null; }
            connect();
            touch("touchstart", 2, 0, 0, 0);
            for (let x = 10; x <= 100; x += 10) touch("touchmove", 2, x, 0, x);
            touch("touchend", 0, 0, 0, 110);
            var steps = sent.length;
            """)
        #expect(text(page, "steps > 8 && sent.every(e => e === 'wheel:400,200,-50,0')") == "true")
        #expect(text(page, "tick(126); tick(142); sent.length > steps") == "true")
        #expect(text(page, "touch('touchstart', 1, 50, 50, 150); tick === null") == "true")
    }

    @Test func cancelledOrPausedScrollDoesNotGlide() throws {
        let page = try load("finger.js")
        page.evaluateScript("""
            var frames = 0;
            function requestAnimationFrame() { frames++; }
            connect();
            touch("touchstart", 2, 0, 0, 0);
            touch("touchmove", 2, 0, 24, 20);
            touch("touchcancel", 0, 0, 0, 25);
            """)
        #expect(text(page, "gesture('gesturestart', 'twotap', 25)") == "stopped")
        page.evaluateScript("""
            touch("touchstart", 2, 0, 0, 100);
            touch("touchmove", 2, 0, 24, 120);
            touch("touchend", 0, 0, 0, 250);
            window.matchMedia = () => ({ matches: true });
            touch("touchstart", 2, 0, 0, 300);
            touch("touchmove", 2, 0, 24, 320);
            touch("touchend", 0, 0, 0, 330);
            """)
        #expect(text(page, "frames") == "0")
    }

    @Test func aSlideMovesThePointerAndATapClicksThere() throws {
        let page = try load("finger.js")
        page.evaluateScript("connect()")
        #expect(text(page, "cursor") == "400,200")  // visible before the first touch

        page.evaluateScript("sent = []; slide(100, 300, 1000)")  // 100 to the right, slowly
        #expect(text(page, "sent.every((event) => event.startsWith('mousemove'))") == "true")
        #expect(text(page, "sent.at(-1)") == "mousemove:485,200")
        for type in ["onetap", "drag", "longpress"] {
            #expect(text(page, "gesture('gesturestart', '\(type)', 2100)") == "stopped")
        }

        // Wherever the finger is, a tap clicks at the pointer.
        page.evaluateScript("touch('touchstart', 1, 20, 20, 5000)")
        #expect(text(page, "gesture('gesturestart', 'onetap', 5050)") == "485,200")
        #expect(text(page, "gesture('gesturestart', 'twotap', 6000)") == "485,200")
    }

    @Test func hostPointerFollowsTheSelectedMonitorWithoutEchoingInput() throws {
        let page = try load("finger.js")
        page.evaluateScript("""
            connect();
            var main = { x: 0, y: 0, width: 1512, height: 982 };
            var extended = { x: 1512, y: 0, width: 800, height: 400 };
            var mouse = { x: 1712, y: 300 };
            followPointer(mouse, main);
            """)
        #expect(text(page, "cursor") == "hidden")
        page.evaluateScript("followPointer({ x: 1712, y: 399 }, extended)")
        #expect(text(page, "cursor") == "200,400")
        page.evaluateScript("followPointer(mouse, extended); resized(container)")
        #expect(text(page, "cursor") == "200,300")
        #expect(text(page, "sent.length") == "0")
        #expect(text(page, "gesture('gesturestart', 'onetap', 1000)") == "200,300")
        page.evaluateScript("slide(100, 300, 2000); followPointer(mouse, extended)")
        #expect(text(page, "gesture('gesturestart', 'twotap', 3200)") == "285,300")
    }

    @Test func pointerFollowsTheDesktopThroughRotationAndRecentering() throws {
        let page = try load("finger.js")
        page.evaluateScript("connect(); slide(100, 300, 1000); touch('touchend', 0, 0, 0, 2200)")
        #expect(text(page, "sent.at(-1)") == "mousemove:485,200")
        page.evaluateScript("""
            remoteScreen.getBoundingClientRect = () => ({ left: 0, top: 300, width: 401, height: 201 });
            resized(remoteScreen);
            """)
        #expect(text(page, "cursor") == "242,400")
        page.evaluateScript("""
            remoteScreen.getBoundingClientRect = () => ({ left: 0, top: 250, width: 401, height: 201 });
            resized(container);
            """)
        #expect(text(page, "cursor") == "242,350")
        page.evaluateScript("touch('touchstart', 1, 20, 20, 2950)")
        #expect(text(page, "gesture('gesturestart', 'onetap', 3000)") == "242,350")
    }

    @Test func aSlideRightAfterATapHoldsTheButton() throws {
        let page = try load("finger.js")
        page.evaluateScript("connect(); touch('touchstart', 1, 20, 20, 0); gesture('gesturestart', 'onetap', 50)")
        page.evaluateScript("sent = []; slide(100, 300, 150); touch('touchend', 0, 0, 0, 1200)")
        #expect(text(page, "sent[0]") == "gesturestart:400,200")
        #expect(text(page, "sent.at(-1)") == "gestureend:485,200")
    }

    @Test func aLongPressIsLeftToNoVNC() throws {
        let page = try load("finger.js")
        page.evaluateScript("connect(); touch('touchstart', 1, 20, 20, 0)")
        #expect(text(page, "gesture('gesturestart', 'longpress', 1000)") == "400,200")
        page.evaluateScript("touch('touchmove', 1, 80, 20, 1100)")
        #expect(text(page, "gesture('gestureend', 'longpress', 1200)") == "400,200")  // so the button is released
    }

    @Test func thePointerStaysOnTheScreen() throws {
        let page = try load("finger.js")
        page.evaluateScript("connect(); touch('touchstart', 1, 0, 0, 0); touch('touchmove', 1, 10, 10, 10)")
        page.evaluateScript("touch('touchmove', 1, 900, 900, 20)")
        #expect(text(page, "sent.at(-1)") == "mousemove:800,400")
    }

    @Test func ignoresSafarisOwnGestureEvents() throws {
        let page = try load("finger.js")
        page.evaluateScript("connect(); touch('touchstart', 1, 20, 20, 0)")
        page.evaluateScript("listeners.gesturestart({ type: 'gesturestart', detail: 0, timeStamp: 10 })")
        #expect(page.exception == nil, "\(page.exception?.toString() ?? "")")
        #expect(text(page, "gesture('gesturestart', 'onetap', 50)") == "400,200")
    }

    private static let web = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../Web")

    private func text(_ page: JSContext, _ script: String) -> String {
        page.evaluateScript(script)?.toString() ?? ""
    }

    private func load(
        _ file: String = "main.js", hash: String = "", savedKey: String? = nil, standalone: Bool = false,
        macTouchPoints: Int? = nil
    ) throws -> JSContext {
        let script = try String(contentsOf: Self.web.appending(path: file), encoding: .utf8)
            .replacing(#/(?m)^import .*$/#, with: "")  // the fake browser provides these
            .replacing("export function ", with: "function ")

        let page = try #require(JSContext())
        page.evaluateScript(Self.browser)
        if file == "finger.js" {
            for module in ["scroll.js", "zoom.js"] {
                let source = try String(contentsOf: Self.web.appending(path: module), encoding: .utf8)
                page.evaluateScript(source.replacing("export function ", with: "function "))
                #expect(page.exception == nil)
            }
        }
        if file == "main.js" {
            let offline = try String(contentsOf: Self.web.appending(path: "offline.js"), encoding: .utf8)
            page.evaluateScript(offline.replacing("export ", with: ""))
            #expect(page.exception == nil)
        }
        if standalone {
            if macTouchPoints != nil {
                page.evaluateScript("window.matchMedia = query => ({ matches: query === '(display-mode: standalone)' })")
            } else {
                page.evaluateScript("window.navigator = { standalone: true }")
            }
        }
        if let macTouchPoints {
            page.evaluateScript("window.navigator = { userAgent: 'Mozilla/5.0 (Macintosh)', maxTouchPoints: \(macTouchPoints) }")
        }
        page.evaluateScript("location.hash = '\(hash)'")
        if let savedKey { page.evaluateScript("saved.deviceKey = '\(savedKey)'") }
        page.evaluateScript("'use strict';" + script)  // as in a module
        #expect(page.exception == nil, "\(page.exception?.toString() ?? "")")
        return page
    }

    private static let browser = """
    var window = globalThis, saved = {}, messages = [], keys = [], settings = null;
    var UI = { start(options) { settings = options.settings; }, sendKey(...key) { keys.push(key); },
               rfb: { sendKey(...key) { keys.push(key); } } };
    var attempts = 0, reachable = true;
    var AbortSignal = { timeout() {} };
    async function fetch() { return { ok: reachable, json: () => ({ name: "MacRemote" }) }; }
    Object.assign(UI, {
        connect() { attempts++; }, disconnectFinished() { UI.connected = false; },
        hideStatus() {}, showStatus() {}, closeConnectPanel() {}, securityFailed() {}
    });
    var cursor;
    UI.rfb._cursor = {
        move(x, y) { cursor = Math.round(x) + "," + Math.round(y); },
        _hideCursor() { cursor = "hidden"; }
    };
    var location = { hash: "", reload() {} };
    var history = { replaceState() {} };
    var localStorage = { getItem: (key) => saved[key] ?? null, setItem: (key, value) => { saved[key] = value; } };
    var crypto = { getRandomValues: (bytes) => bytes.fill(7) };
    var listeners = {};
    function touch(name, count, x, y, timeStamp, changed = count) {
        const touches = Array.from({ length: count }, (_, i) => ({ clientX: x + i * 40, clientY: y }));
        listeners[name]({ touches, changedTouches: touches.slice(0, changed), timeStamp, target: remoteScreen });
    }
    // What noVNC gets to see of a gesture: its position, or nothing.
    function gesture(name, type, timeStamp) {
        let stopped = false;
        const event = new CustomEvent(name, { detail: { type, clientX: 1, clientY: 1 } });
        Object.assign(event, { timeStamp, stopPropagation() { stopped = true; } });
        listeners[name](event);
        return stopped ? "stopped" : Math.round(event.detail.clientX) + "," + Math.round(event.detail.clientY);
    }
    // One finger, in steps of 10 that each take 100 ms.
    function slide(distance, x, timeStamp) {
        touch("touchstart", 1, x, 50, timeStamp);
        for (let step = 10; step <= distance + 10; step += 10) {
            touch("touchmove", 1, x + step, 50, timeStamp + step * 10);
        }
    }
    var CustomEvent = class { constructor(type, { detail }) { this.type = type; this.detail = detail; } };
    var MouseEvent = class { constructor(type, detail) { this.type = type; this.detail = detail; } };
    var WheelEvent = MouseEvent;
    var sent = [];
    var remoteScreen = {
        getBoundingClientRect: () => ({ left: 0, top: 0, width: 801, height: 401 }),
        dispatchEvent: ({ type, detail }) => {
            const delta = type === "wheel" ? "," + detail.deltaX + "," + detail.deltaY : "";
            sent.push(type + ":" + Math.round(detail.clientX) + "," + Math.round(detail.clientY) + delta);
        },
    };
    var hasSession = false, connect = null;
    var MutationObserver = class {
        constructor(callback) { connect = () => { hasSession = true; callback(); resized(remoteScreen); }; }
        observe() {}
    };
    var observed = new Map();
    function resized(target) { observed.get(target)?.(); }
    var ResizeObserver = class {
        constructor(callback) { this.callback = callback; }
        observe(target) { observed.set(target, this.callback); }
        disconnect() { observed.clear(); }
    };
    var elements = {};
    var document = {
        addEventListener(name, callback) { listeners[name] = callback; },
        querySelectorAll: () => [],
        getElementById: id => elements[id] ??= ({
            reset() {}, setCustomValidity() {},
            addEventListener: (name, listener) => { listeners[name] = listener; },
            querySelector: () => remoteScreen,
        }),
        createElement: () => ({
            children: [], remove() {}, append(...items) { this.children.push(...items); },
            setAttribute() {}, showModal() {}, button: { click() { this.onclick(); } },
            querySelector(name) { return name === "button" ? this.button : {}; }
        }),
        body: {
            classList: { contains: () => false },
            append(message) { if (message.className === "macremote_message") messages.push(message.children[0].textContent); }
        },
        documentElement: { classList: { remove() {}, contains: () => hasSession } },
    };
    function addEventListener() {}
    window.WebSocket = class {
        constructor(url, protocols) { this.protocols = protocols; this.listeners = {}; }
        addEventListener(name, listener) { this.listeners[name] = listener; }
        fire(name) {
            if (name === "close") UI.disconnectFinished({ detail: { clean: !!this.opened } });
            else { this.opened = true; this.listeners[name](); }
        }
    };
    """
}

// Abracadabra en la batería: app para iPad (Swift Playgrounds)
// Abre la web de práctica y le pasa los golpes de la batería por MIDI (cable USB).
import SwiftUI
import WebKit
import CoreMIDI
import AVFoundation

let appURL = URL(string: "https://egeamanel-pixel.github.io/abracadabra-bateria/?app=1")!

nonisolated(unsafe) var bridgeWeb: WKWebView?
nonisolated(unsafe) var midiClient = MIDIClientRef()
nonisolated(unsafe) var midiPort = MIDIPortRef()
nonisolated(unsafe) var midiConnected: [MIDIEndpointRef] = []

// Se mete en la página antes de que cargue: le da MIDI como si fuera un navegador de ordenador.
let midiShim = """
(function () {
  window.__nativeMidi = true;
  var listeners = [];
  var input = { id: 'ipad-usb', name: 'Batería (USB)', manufacturer: '', type: 'input', state: 'connected', connection: 'open',
    onmidimessage: null,
    addEventListener: function (t, f) { if (t === 'midimessage' && listeners.indexOf(f) < 0) listeners.push(f); },
    removeEventListener: function (t, f) { listeners = listeners.filter(function (x) { return x !== f; }); },
    open: function () { return Promise.resolve(input); }, close: function () { return Promise.resolve(input); } };
  var access = { inputs: new Map(), outputs: new Map(), sysexEnabled: false, onstatechange: null,
    addEventListener: function () {}, removeEventListener: function () {} };
  window.__midiIn = function (bytes) {
    var now = performance.now();
    var ev = { data: new Uint8Array(bytes), timeStamp: now, receivedTime: now, target: input };
    if (typeof input.onmidimessage === 'function') input.onmidimessage(ev);
    listeners.forEach(function (f) { f(ev); });
  };
  window.__midiNames = function (names) {
    access.inputs.clear();
    if (names.length) { input.name = names.join(', '); access.inputs.set(input.id, input); }
    if (typeof access.onstatechange === 'function') access.onstatechange({ port: input });
  };
  navigator.requestMIDIAccess = function () { return Promise.resolve(access); };
})();
"""

func sendJS(_ js: String) {
    Task { @MainActor in bridgeWeb?.evaluateJavaScript(js, completionHandler: nil) }
}

func connectAllMIDI() {
    for src in midiConnected { MIDIPortDisconnectSource(midiPort, src) }
    midiConnected = []
    var names: [String] = []
    for i in 0..<MIDIGetNumberOfSources() {
        let src = MIDIGetSource(i)
        MIDIPortConnectSource(midiPort, src, nil)
        midiConnected.append(src)
        var cf: Unmanaged<CFString>?
        MIDIObjectGetStringProperty(src, kMIDIPropertyDisplayName, &cf)
        names.append(cf.map { $0.takeRetainedValue() as String } ?? "MIDI")
    }
    let list = names.map { "'" + $0.replacingOccurrences(of: "'", with: "") + "'" }.joined(separator: ",")
    sendJS("window.__midiNames&&window.__midiNames([\(list)])")
}

func startMIDI() {
    MIDIClientCreateWithBlock("Abracadabra" as CFString, &midiClient) { _ in
        // Se ha enchufado o desenchufado algo
        connectAllMIDI()
    }
    MIDIInputPortCreateWithBlock(midiClient, "Entrada" as CFString, &midiPort) { list, _ in
        var bytes: [UInt8] = []
        for packet in list.unsafeSequence() {
            let n = Int(packet.pointee.length)
            withUnsafeBytes(of: packet.pointee.data) { raw in bytes.append(contentsOf: raw.prefix(n)) }
        }
        if bytes.isEmpty { return }
        sendJS("window.__midiIn&&window.__midiIn([" + bytes.map { String($0) }.joined(separator: ",") + "])")
    }
    connectAllMIDI()
}

struct ContentView: View {
    var body: some View {
        MIDIWebView().ignoresSafeArea(.container, edges: .bottom)
    }
}

@MainActor
final class NavDelegate: NSObject, WKNavigationDelegate {
    // Cuando la página termina de cargar, le decimos qué batería hay conectada.
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { connectAllMIDI() }
}

struct MIDIWebView: UIViewRepresentable {
    func makeCoordinator() -> NavDelegate { NavDelegate() }

    func makeUIView(context: Context) -> WKWebView {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.userContentController.addUserScript(
            WKUserScript(source: midiShim, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let web = WKWebView(frame: .zero, configuration: cfg)
        web.navigationDelegate = context.coordinator
        bridgeWeb = web
        startMIDI()
        web.load(URLRequest(url: appURL))
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

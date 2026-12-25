// Goals on Glass · SPDX-License-Identifier: Apache-2.0
import Flutter
import Foundation
import Network

/// Finds one paired TV on this Wi-Fi after its address changed. The TV
/// announces a random number, and only that number is looked for. The answer is
/// just where to try: the certificate decides whether it is the right TV.
@MainActor
final class TvFinder {
  private var searches: [ObjectIdentifier: Search] = [:]

  static func register(_ messenger: FlutterBinaryMessenger) {
    let finder = TvFinder()
    let channel = FlutterMethodChannel(name: "goals_on_glass/find", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "find" else { result(FlutterMethodNotImplemented); return }
      guard let request = call.arguments as? [String: Any],
            let name = request["name"] as? String, !name.isEmpty,
            let seconds = request["seconds"] as? Double, seconds > 0 else {
        result(FlutterError(code: "invalid", message: nil, details: nil))
        return
      }
      finder.look(for: name, seconds: seconds, result)
    }
  }

  private func look(for name: String, seconds: Double, _ result: @escaping FlutterResult) {
    let search = Search(name: name)
    let id = ObjectIdentifier(search)
    searches[id] = search
    search.start(seconds: seconds) { [weak self] place in
      self?.searches[id] = nil
      result(place)
    }
  }

  @MainActor
  private final class Search {
    private let name: String
    private let browser: NWBrowser
    private var probes: [NWEndpoint: NWConnection] = [:]
    private var answer: (([String: Any]?) -> Void)?

    init(name: String) {
      self.name = name
      browser = NWBrowser(for: .bonjour(type: "_goalsonglass._tcp", domain: nil), using: .tcp)
    }

    func start(seconds: Double, _ answer: @escaping ([String: Any]?) -> Void) {
      self.answer = answer
      browser.browseResultsChangedHandler = { [weak self] results, _ in
        MainActor.assumeIsolated { self?.check(results.map(\.endpoint)) }
      }
      // It waits while iOS asks about the local network, and carries on if allowed.
      browser.start(queue: .main)
      DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
        MainActor.assumeIsolated { self?.finish(nil) }
      }
    }

    private func check(_ found: [NWEndpoint]) {
      for endpoint in found where probes[endpoint] == nil {
        // Android adds " (2)" while an earlier announcement is still remembered.
        guard case .service(let service, _, _, _) = endpoint,
              service == name || service.hasPrefix(name + " (") else { continue }
        probe(endpoint)
      }
    }

    /// Bonjour gives a name. Connecting is how iOS turns it into an address.
    private func probe(_ endpoint: NWEndpoint) {
      let options = NWParameters.tcp
      if let ip = options.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
        ip.version = .v4
      }
      let connection = NWConnection(to: endpoint, using: options)
      probes[endpoint] = connection
      connection.stateUpdateHandler = { [weak self, weak connection] state in
        MainActor.assumeIsolated {
          guard case .ready = state,
                case .hostPort(.ipv4(let address), let port)? =
                  connection?.currentPath?.remoteEndpoint else { return }
          let host = address.rawValue.map(String.init).joined(separator: ".")
          self?.finish(["host": host, "port": Int(port.rawValue)])
        }
      }
      connection.start(queue: .main)
    }

    private func finish(_ place: [String: Any]?) {
      guard let answer else { return }
      self.answer = nil
      browser.cancel()
      probes.values.forEach { $0.cancel() }
      probes.removeAll()
      answer(place)
    }
  }
}

// Goals on Glass · SPDX-License-Identifier: Apache-2.0
import AVFoundation
import Flutter
import UIKit
import VisionKit

/// One scan. The Flutter editor validates the link before enabling Send.
@available(iOS 16.0, *)
@MainActor
final class BoardScanner: NSObject, DataScannerViewControllerDelegate {
  private var pending: FlutterResult?
  private weak var camera: DataScannerViewController?

  static func register(_ messenger: FlutterBinaryMessenger) {
    let scanner = BoardScanner()
    let channel = FlutterMethodChannel(name: "goals_on_glass/qr", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "scan" else { result(FlutterMethodNotImplemented); return }
      scanner.open(result)
    }
  }

  private func open(_ result: @escaping FlutterResult) {
    guard pending == nil, DataScannerViewController.isSupported else {
      result(FlutterError(code: "unavailable", message: nil, details: nil))
      return
    }
    pending = result
    AVCaptureDevice.requestAccess(for: .video) { granted in
      DispatchQueue.main.async { self.present(granted) }
    }
  }

  private func present(_ granted: Bool) {
    guard granted else {
      finish(FlutterError(code: "denied", message: nil, details: nil))
      return
    }
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    guard DataScannerViewController.isAvailable,
          let host = scenes.first(where: { $0.activationState == .foregroundActive })?
            .windows.first(where: { $0.isKeyWindow })?.rootViewController,
          host.presentedViewController == nil else {
      finish(FlutterError(code: "unavailable", message: nil, details: nil))
      return
    }
    let scanner = DataScannerViewController(
      recognizedDataTypes: [.barcode(symbologies: [.qr])],
      recognizesMultipleItems: false, isHighlightingEnabled: true)
    scanner.delegate = self
    scanner.title = "Scan your TV code"
    scanner.navigationItem.leftBarButtonItem = UIBarButtonItem(
      barButtonSystemItem: .cancel, target: self, action: #selector(cancel))
    let container = UINavigationController(rootViewController: scanner)
    container.modalPresentationStyle = .fullScreen
    camera = scanner
    host.present(container, animated: true) {
      do { try scanner.startScanning() }
      catch { self.finish(FlutterError(code: "unavailable", message: nil, details: nil)) }
    }
  }

  @objc private func cancel() { finish(nil) }

  private func finish(_ value: Any?) {
    guard let result = pending else { return }
    pending = nil
    guard let scanner = camera else { result(value); return }
    camera = nil
    scanner.stopScanning()
    scanner.navigationController?.dismiss(animated: true) { result(value) }
  }

  func dataScanner(_ dataScanner: DataScannerViewController,
                   didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
    for case .barcode(let code) in addedItems {
      if let text = code.payloadStringValue {
        finish(text)
        break
      }
    }
  }

  func dataScanner(_ dataScanner: DataScannerViewController,
                   becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
    finish(FlutterError(code: "unavailable", message: nil, details: nil))
  }
}

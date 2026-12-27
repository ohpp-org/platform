import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  private(set) var strictReviewChannel: StrictReviewChannel?
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    if let registrar = self.registrar(forPlugin: "CryptoChannel") {
      CryptoChannel.register(with: registrar)
      FlutterMethodChannel(name: "dev.ohpp/provider", binaryMessenger: registrar.messenger())
        .setMethodCallHandler { call, result in
          guard call.method == "open", let value = call.arguments as? String,
                let url = URL(string: value), url.scheme == "https", url.host != nil,
                url.user == nil, url.password == nil, url.path.isEmpty,
                url.query == nil, url.fragment == nil else {
            result(false)
            return
          }
          UIApplication.shared.open(url) { opened in result(opened) }
        }
    }
    if let strictRegistrar = self.registrar(forPlugin: "StrictReviewChannel") {
      // Default-inert: one retained owner, no admitted session installed.
      strictReviewChannel = StrictReviewChannel.register(with: strictRegistrar)
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}

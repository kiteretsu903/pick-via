import PickViaSettingsUI

@MainActor
@main
enum PickViaSettingsMain {
  static func main() {
    SettingsHelperRunner.run()
  }
}

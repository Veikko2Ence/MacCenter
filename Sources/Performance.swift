import Foundation
import IOKit.ps

struct Performance: Equatable {
  let intel: Bool
  let saving: Bool
  let hot: Bool
  init(
    intel: Bool, battery: Bool, automatic: Bool, lowPower: Bool, thermal: ProcessInfo.ThermalState
  ) {
    self.intel = intel
    saving = lowPower || (automatic && battery)
    hot = thermal == .serious || thermal == .critical
  }

  static func current(automatic: Bool) -> Self {
    #if arch(x86_64)
      let intel = true
    #else
      let intel = false
    #endif
    let info = ProcessInfo.processInfo
    let source = IOPSCopyPowerSourcesInfo()?.takeRetainedValue()
    let power = IOPSGetProvidingPowerSourceType(source)?.takeUnretainedValue() as String?
    return Self(
      intel: intel, battery: power == kIOPSBatteryPowerValue, automatic: automatic,
      lowPower: info.isLowPowerModeEnabled, thermal: info.thermalState)
  }

  var fps: Int32 { hot ? 2 : saving ? (intel ? 4 : 5) : (intel ? 8 : 10) }
  var ocrLimit: Int { hot || saving ? 2048 : (intel ? 2560 : 3072) }
  var sampleInterval: TimeInterval { hot ? 10 : saving ? 6 : 2 }
  var scanInterval: TimeInterval { hot ? 60 : saving ? 45 : 10 }
}

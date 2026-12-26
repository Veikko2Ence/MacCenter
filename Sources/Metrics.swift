import Foundation
import IOKit.ps

struct Ticks {
  let busy: UInt32, idle: UInt32
  init() {
    var stat = host_cpu_load_info()
    var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: stat) / 4)
    let host = mach_host_self()
    defer { mach_port_deallocate(mach_task_self_, host) }
    _ = withUnsafeMutablePointer(to: &stat) { p in
      p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
      }
    }
    let (user, system, free, nice) = stat.cpu_ticks
    busy = user &+ system &+ nice
    idle = free
  }
}

struct Pulse {
  let ticks = Ticks()
  let cpu: Double, used: UInt64, total = ProcessInfo.processInfo.physicalMemory
  var ram: Double { Double(used) / Double(total) }
  let thermal: String
  let battery: String
  let totalDisk, freeDisk: Int64
  init(previous: Ticks) {
    let delta = Double(ticks.busy &- previous.busy)
    cpu = delta / max(1, delta + Double(ticks.idle &- previous.idle))
    var vm = vm_statistics64()
    var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: vm) / 4)
    let host = mach_host_self()
    defer { mach_port_deallocate(mach_task_self_, host) }
    _ = withUnsafeMutablePointer(to: &vm) { p in
      p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        host_statistics64(host, HOST_VM_INFO64, $0, &count)
      }
    }
    used = min(
      total,
      UInt64(
        vm.internal_page_count - min(vm.internal_page_count, vm.purgeable_count) + vm.wire_count
          + vm.compressor_page_count) * UInt64(vm_kernel_page_size))
    let disk = try? FileManager.default.homeDirectoryForCurrentUser.resourceValues(forKeys: [
      .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
    ])
    totalDisk = Int64(disk?.volumeTotalCapacity ?? 0)
    freeDisk = Int64(disk?.volumeAvailableCapacity ?? 0)
    switch ProcessInfo.processInfo.thermalState {
    case .nominal: thermal = "В норме"
    case .fair: thermal = "Умеренный нагрев"
    case .serious: thermal = "Сильный нагрев"
    case .critical: thermal = "Критический нагрев"
    @unknown default: thermal = "Нет данных"
    }
    battery = Self.power()
  }
  private static func power() -> String {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
      let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
    else { return "Нет данных" }
    for source in sources {
      guard
        let data = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue()
          as? [String: Any], let current = data[kIOPSCurrentCapacityKey] as? Int,
        let maxValue = data[kIOPSMaxCapacityKey] as? Int, maxValue > 0
      else { continue }
      let ac = data[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
      return "\(100*current/maxValue)% · " + (ac ? "Сеть" : "Аккумулятор")
    }
    return "От сети"
  }
}

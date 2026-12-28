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
  let compressed: UInt64, swap: UInt64?
  let cpu: Double, used: UInt64, total = ProcessInfo.processInfo.physicalMemory
  var ram: Double { Double(used) / Double(total) }
  let thermal: String
  let hot: Bool
  let battery: String
  let totalDisk, freeDisk: Int64
  private let detailsAt: Date
  init(previous: Ticks, cached: Pulse? = nil) {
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
    compressed = UInt64(vm.compressor_page_count) * UInt64(vm_kernel_page_size)
    var usage = xsw_usage()
    var length = MemoryLayout.size(ofValue: usage)
    swap = sysctlbyname("vm.swapusage", &usage, &length, nil, 0) == 0 ? usage.xsu_used : nil
    used = min(
      total,
      UInt64(
        vm.internal_page_count - min(vm.internal_page_count, vm.purgeable_count) + vm.wire_count
          + vm.compressor_page_count) * UInt64(vm_kernel_page_size))
    // Battery level and free space change much more slowly than CPU usage.
    if let cached, Date().timeIntervalSince(cached.detailsAt) < 30 {
      detailsAt = cached.detailsAt
      totalDisk = cached.totalDisk
      freeDisk = cached.freeDisk
      battery = cached.battery
    } else {
      detailsAt = Date()
      battery = Self.power()
      let disk = try? FileManager.default.homeDirectoryForCurrentUser.resourceValues(forKeys: [
        .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
      ])
      totalDisk = Int64(disk?.volumeTotalCapacity ?? 0)
      freeDisk = Int64(disk?.volumeAvailableCapacity ?? 0)
    }
    hot = ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
    switch ProcessInfo.processInfo.thermalState {
    case .nominal: thermal = "В норме"
    case .fair: thermal = "Умеренный нагрев"
    case .serious: thermal = "Сильный нагрев"
    case .critical: thermal = "Критический нагрев"
    @unknown default: thermal = "Нет данных"
    }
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

struct BatteryHealth {
  let capacity: Int?, cycles: Int?, estimated: Bool
  var wear: Int? { capacity.map { 100 - $0 } }
  init(system: Int?, values: [String: Int]) {
    cycles = values["CycleCount"].flatMap { $0 >= 0 ? $0 : nil }
    if let system, (1...100).contains(system) {
      capacity = system
      estimated = false
      return
    }
    estimated = true
    // A normalized MaxCapacity of 100 cannot be compared to mAh.
    guard let design = values["DesignCapacity"], design > 100,
      let full = ["NominalChargeCapacity", "AppleRawMaxCapacity", "MaxCapacity"].compactMap({
        values[$0]
      }).first(where: { $0 > 100 && Double($0) <= Double(design) * 1.25 })
    else {
      capacity = nil
      return
    }
    capacity = min(100, Int((100 * Double(full) / Double(design)).rounded()))
  }
  static func read() -> BatteryHealth? {
    let service = IOServiceGetMatchingService(
      kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
    guard service != 0 else { return nil }
    defer { IOObjectRelease(service) }
    var values: [String: Int] = [:]
    for name in [
      "CycleCount", "DesignCapacity", "NominalChargeCapacity", "AppleRawMaxCapacity", "MaxCapacity",
    ] {
      values[name] =
        IORegistryEntryCreateCFProperty(service, name as CFString, nil, 0)?.takeRetainedValue()
        as? Int
    }
    var system: Int?
    var tool = "/usr/sbin/system_profiler"
    var args = ["SPPowerDataType", "-json"]
    #if arch(x86_64)
      // Under Rosetta the Intel reporter omits Apple's maximum capacity percentage.
      var translated: Int32 = 0
      var length = MemoryLayout.size(ofValue: translated)
      if sysctlbyname("sysctl.proc_translated", &translated, &length, nil, 0) == 0
        && translated == 1
      {
        args = ["-arm64", tool] + args
        tool = "/usr/bin/arch"
      }
    #endif
    if let raw = try? command(tool, args),
      let json = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
      let records = json["SPPowerDataType"] as? [[String: Any]],
      let info = records.compactMap({ $0["sppower_battery_health_info"] as? [String: Any] }).first,
      let text = info["sppower_battery_health_maximum_capacity"] as? String
    {
      system = Int(text.filter(\.isNumber))
    }
    return BatteryHealth(system: system, values: values)
  }
}

func memoryText(_ bytes: UInt64) -> String {
  let gb = bytes >= 1 << 30
  let value = Double(bytes) / (gb ? 1_073_741_824 : 1_048_576)
  return value.formatted(
    .number.locale(Locale(identifier: "ru_RU")).precision(.fractionLength(0...2)))
    + (gb ? " ГБ" : " МБ")
}
func pressureLevel() -> Int32 {
  var level: Int32 = 0
  var size = MemoryLayout.size(ofValue: level)
  _ = sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0)
  return level
}

struct Advice {
  enum Kind { case memory, disk, heat }
  let kind: Kind, title: String, tip: String
}
func advice(pressure: Int32, freeGB: Double?, hot: Bool) -> [Advice] {
  var result = [Advice]()
  if pressure == 2 || pressure == 4 {
    result.append(
      Advice(
        kind: .memory,
        title: pressure == 4 ? "Памяти почти не осталось" : "Mac требуется больше памяти",
        tip: "Сохраните работу и закройте приложения или вкладки, которыми сейчас не пользуетесь."))
  }
  if let freeGB, freeGB < 10 {
    result.append(
      Advice(
        kind: .disk, title: "На диске меньше 10 ГБ",
        tip: "Посмотрите, какие файлы занимают место. Перед удалением проверьте, нужны ли они вам.")
    )
  }
  if hot {
    result.append(
      Advice(
        kind: .heat, title: "Mac сильно нагрелся",
        tip: "Приостановите ресурсоёмкие задачи и дайте Mac остыть."))
  }
  return result
}

import AppKit
import Foundation

func currentRSSMegabytes() -> Double {
    var info = mach_task_basic_info()
    var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
    let result = withUnsafeMutablePointer(to: &info) { ptr in
        ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
            task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), intPtr, &count)
        }
    }
    guard result == KERN_SUCCESS else { return -1.0 }
    return Double(info.resident_size) / (1024.0 * 1024.0)
}

func assertCheck(_ cond: @autoclosure () -> Bool, _ message: String) -> Bool {
    if !cond() {
        print("ASSERT FAIL: \(message)")
        return false
    }
    return true
}

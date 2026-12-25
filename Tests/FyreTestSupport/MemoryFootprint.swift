@preconcurrency import Darwin

/// How many bytes of memory the process uses, as the system counts them before it ends an app that takes too much.
public func memoryFootprint() -> Int {
    var usage = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &usage) { usage in
        usage.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    precondition(result == KERN_SUCCESS)
    return Int(usage.phys_footprint)
}

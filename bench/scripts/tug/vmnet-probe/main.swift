import Foundation
import vmnet

let arguments = CommandLine.arguments.dropFirst()
let subnet = arguments.first(where: { $0.contains(".") })
let holdSeconds = arguments.first(where: { $0.hasPrefix("hold=") }).flatMap { Int($0.dropFirst(5)) } ?? 0
let skipStop = arguments.contains("nostop")

var status = vmnet_return_t.VMNET_SUCCESS
guard let configuration = vmnet_network_configuration_create(.VMNET_SHARED_MODE, &status) else {
    print("configuration failed \(status.rawValue)"); exit(1)
}
if let subnet {
    var address = in_addr(s_addr: inet_addr(subnet)), mask = in_addr(s_addr: inet_addr("255.255.255.0"))
    status = vmnet_network_configuration_set_ipv4_subnet(configuration, &address, &mask)
    guard status == .VMNET_SUCCESS else { print("set subnet failed \(status.rawValue)"); exit(1) }
}
guard let network = vmnet_network_create(configuration, &status) else {
    print("network create failed \(status.rawValue)"); exit(1)
}
let description = xpc_dictionary_create(nil, nil, 0)
xpc_dictionary_set_bool(description, vmnet_allocate_mac_address_key, false)
let done = DispatchSemaphore(value: 0)
var started = vmnet_return_t.VMNET_FAILURE
var gateway = "?"
let interface = vmnet_interface_start_with_network(network, description, .global()) { result, parameters in
    started = result
    if let parameters, let start = xpc_dictionary_get_string(parameters, vmnet_start_address_key) { gateway = String(cString: start) }
    done.signal()
}
guard let interface else { print("interface start returned nil"); exit(1) }
done.wait()
print("interface start \(started.rawValue) gateway \(gateway)")
guard started == .VMNET_SUCCESS else { exit(1) }
if holdSeconds > 0 { sleep(UInt32(holdSeconds)) }
if skipStop { exit(0) }
let stopped = DispatchSemaphore(value: 0)
var stopStatus = vmnet_return_t.VMNET_FAILURE
_ = vmnet_stop_interface(interface, .global()) { result in stopStatus = result; stopped.signal() }
stopped.wait()
print("interface stop \(stopStatus.rawValue)")

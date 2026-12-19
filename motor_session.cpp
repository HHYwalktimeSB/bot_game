#include "motor_session.hpp"
#include <optional>
#include "robot_sim/mock_devices.hpp"
#include <algorithm>
#include <array>
#include <fstream>
#include <filesystem>
#include <iomanip>
#include <sstream>
#include <atomic>
using std::atomic_signal_fence;
using std::memory_order_seq_cst;
#include "c/robot_radio.h"
#include "guest_sdk/c/collection_protocol.h"
#include <iostream>

namespace {
using namespace robot_sim;

struct CollectionDevice {
    unsigned address;
    unsigned size;
};

constexpr CollectionDevice collection_devices[]{
    {COLLECT_RANGE, ROBOT_SENSOR_RANGE_SIZE}, {COLLECT_LIDAR, COLLECT_LIDAR_SIZE},
    {COLLECT_RESOURCES, COLLECT_RESOURCE_SIZE}, {COLLECT_GRIP, COLLECT_GRIP_SIZE},
    {COLLECT_POSE, COLLECT_POSE_SIZE}
};

void publish_collection(std::istream& request, Simulation& sim, RobotId robot) {
    for (const auto [address, size] : collection_devices) {
        std::string hex;
        if (!(request >> hex)) throw std::invalid_argument("missing collection device frame");
        if (hex == "-") continue;
        if (hex.size() != size * 2 || hex.find_first_not_of("0123456789abcdef") != std::string::npos)
            throw std::invalid_argument("invalid collection device frame");
        std::vector<uint8_t> frame(size);
        const auto digit = [](char c) { return c <= '9' ? c - '0' : c - 'a' + 10; };
        for (unsigned i = 0; i < size; ++i)
            frame[i] = uint8_t(16 * digit(hex[2 * i]) + digit(hex[2 * i + 1]));
        sim.publish_i2c(robot, uint8_t(address), frame);
    }
}

void print_values(std::ostream& out, const std::vector<uint32_t>& values) {
    out << '[';
    for (size_t i = 0; i < values.size(); ++i)
        out << (i ? "," : "") << values[i];
    out << ']';
}

std::string debug_request(std::istream& request, Simulation& sim, RobotId robot,
                          const Module& module) {
    constexpr auto invalid = R"({"ok":false,"error":"invalid debug request or state"})";
    std::string command;
    request >> command;
    std::ostringstream out;
    if (command == "inspect") {
        const auto status = sim.inspect(robot);
        out << R"({"ok":true,"finished":)" << std::boolalpha << (status.state == RunState::finished)
            << R"(,"faulted":)" << !status.fault.empty() << R"(,"stop":)";
        if (!status.debug_stop) {
            out << "null}";
        } else {
            const auto& stop = *status.debug_stop;
            const auto state = sim.debug_snapshot(robot, stop.id).value();
            constexpr std::array reasons{"entry", "pause", "breakpoint", "step", "trap"};
            out << R"({"id":")" << stop.id << R"(","reason":")" << reasons[size_t(stop.reason)]
                << R"(","instructions":")" << state.instructions << R"(","globals":)";
            print_values(out, state.globals);
            out << R"(,"frames":[)";
            for (size_t i = 0; i < state.frames.size(); ++i) {
                const auto& frame = state.frames[i];
                out << (i ? "," : "") << R"({"function":)" << frame.location.function
                    << R"(,"instruction":)" << frame.location.instruction
                    << R"(,"irq":)" << frame.irq << R"(,"locals":)";
                print_values(out, frame.locals);
                out << R"(,"operands":)";
                print_values(out, frame.operands);
                out << '}';
            }
            out << "]}}";
        }
    } else if (command == "pause") {
        return sim.debug_pause(robot) ? R"({"ok":true})" : invalid;
    } else if (command == "resume") {
        uint64_t id;
        std::string mode;
        if (!(request >> id >> mode)) return invalid;
        constexpr std::array names{"run", "into", "over", "out"};
        const auto match = std::ranges::find(names, mode);
        if (match == names.end()) return invalid;
        return sim.debug_resume(robot, id, DebugResume(match - names.begin()))
            ? R"({"ok":true})" : invalid;
    } else if (command == "breakpoints") {
        size_t count;
        if (!(request >> count) || count > 4096) return invalid;
        std::vector<ExecutionLocation> locations(count);
        for (auto& [function, instruction] : locations)
            if (!(request >> function >> instruction)) return invalid;
        return sim.set_breakpoints(robot, locations) ? R"({"ok":true})" : invalid;
    } else if (command == "code") {
        size_t function;
        if (!(request >> function) || function >= debug_function_count(module)) return invalid;
        const auto instructions = debug_instructions(module, function);
        out << R"({"ok":true,"instructions":[)";
        for (size_t i = 0; i < instructions.size(); ++i)
            out << (i ? "," : "") << '[' << instructions[i].wasm_offset << ','
                << unsigned(instructions[i].opcode) << ']';
        out << "]}";
    } else if (command == "functions") {
        out << R"({"ok":true,"count":)" << debug_function_count(module) << '}';
    } else if (command == "ram") {
        uint64_t id;
        size_t address, count;
        if (!(request >> id >> address >> count)) return invalid;
        const auto bytes = sim.debug_read_ram(robot, id, address, count);
        if (!bytes) return invalid;
        out << R"({"ok":true,"hex":")" << std::hex << std::setfill('0');
        for (const auto byte : *bytes) out << std::setw(2) << unsigned(byte);
        out << R"("})";
    } else {
        return invalid;
    }
    return out.str();
}
}


using namespace robot_sim;

struct MotorSession::Impl {
    Simulation simulator{SimulatorConfig{60, 1}};
    std::shared_ptr<const Module> module;
    RobotId robot;
    std::optional<MockMotor> left, right;
    static constexpr uint8_t radio_address = 0x32;
    unsigned tick = 0;
    uint16_t sequence = 0;
    uint64_t instructions = 0, native_instructions = 0;
    bool debug, compact;

    Impl(std::shared_ptr<const Module> program, bool collection_mode, bool debugging, bool jit,bool fleet)
        : module(std::move(program)), debug(debugging), compact(fleet && !debugging) {
        if (!module) throw std::invalid_argument("missing WASM module");
        RobotConfig config;
        if (collection_mode) config.active_cu_per_second = 12000000;
        config.ram_pages = 1;
        config.controller = ControllerConfig{.protocol = Protocol::i2c,
                                              .dma_max_bytes = collection_mode ? 256u : 64u,
                                              .bytes_per_second = 1000000};
        config.debug = debug ? DebugMode::stop_on_entry : DebugMode::disabled;
        config.execution = !jit ? ExecutionMode::interpreter :
            (compact ? ExecutionMode::fleet : ExecutionMode::automatic);
        robot = simulator.add_robot(config, module);
        left.emplace(simulator, robot, MockMotorConfig{}, 0x30);
        right.emplace(simulator, robot, MockMotorConfig{}, 0x31);
        simulator.attach_i2c(robot, radio_address,
                             I2cDeviceConfig{std::vector<uint8_t>(ROBOT_RADIO_MAX_FRAME)});
        for (const auto [address, size] : collection_devices)
            simulator.attach_i2c(robot, uint8_t(address), I2cDeviceConfig{std::vector<uint8_t>(size)});
        simulator.attach_i2c(robot, COLLECT_ACTUATOR,
            I2cDeviceConfig{.registers = {0, 0, 0, 0, 0}, .writable = true,
                            .trigger_register = 3, .status_register = 4, .writable_prefix = 3,
                            .latch_until_ack = true, .max_command = COLLECT_DELIVER});
    }

    std::string run(const std::string& line) {
        std::ostringstream out;
        std::istringstream request(line);
        std::string command;
        int left_input, right_input;
        request >> command;
        if (command == "debug") {
            return (debug ? debug_request(request, simulator, robot, *module)
                                : R"({"ok":false,"error":"debugging disabled"})");
        }
        const bool collecting = command == "collect";
        if ((!collecting && command != "tick") || !(request >> left_input >> right_input) ||
            left_input < -1000 || left_input > 1000 ||
            right_input < -1000 || right_input > 1000)
            throw std::invalid_argument("expected tick and two normalized track values");
        if (collecting) publish_collection(request, simulator, robot);
        auto result=advance(left_input,right_input);
        if (result.stopped) return "debug_event";
        if (result.finished) return "finished";
        out << result.left << ' ' << result.right;
        if (collecting) out << ' ' << result.action << ' ' << result.track << ' ' << result.status;
        return out.str();
    }

    MotorOutput advance(int left_input,int right_input,VmProbe* probe=nullptr) {
        if (tick++ % 3 == 0) {
            std::array<uint8_t, ROBOT_RADIO_MAX_FRAME> frame{};
            robot_radio_encode(ROBOT_RADIO_DRIVE, sequence++,
                               left_input + 1000, right_input + 1000, frame.data());
            simulator.publish_i2c(robot, radio_address, frame);
        }
        const auto step = simulator.step({},probe);
        unsigned action = 0;
        for (const auto& measurement : step.measurements) {
            if (measurement.request.address != COLLECT_ACTUATOR) continue;
            action = measurement.request.command;
            const auto registers = simulator.i2c_registers(robot, COLLECT_ACTUATOR);
            const std::array<uint8_t, 5> acknowledged{registers[0], registers[1], registers[2], 0, 0};
            simulator.publish_i2c(robot, COLLECT_ACTUATOR, acknowledged, true);
        }
        bool finished;
        if (compact) {
            const auto state=simulator.execution_state(robot);
            instructions=state.instructions;
            native_instructions=state.native_instructions;
            if (!state.fault.empty()) throw std::runtime_error(state.fault);
            finished=state.state==RunState::finished;
        } else {
            const auto state=simulator.inspect(robot);
            instructions=state.instructions;
            native_instructions=state.native_instructions;
            finished=state.state==RunState::finished;
            if (debug && (state.debug_stop || finished)) return {.stopped=true};
            if (!state.fault.empty()) throw std::runtime_error(state.fault);
        }
        auto act=simulator.i2c_registers(robot,COLLECT_ACTUATOR);
        return {left->commanded_rpm(),right->commanded_rpm(),action,
                unsigned(act[0] | (act[1]<<8)),act[2],finished};
    }
};

MotorSession::MotorSession(const std::vector<uint8_t>& bytes, bool collection, bool debug)
    : MotorSession(robot_sim::validate(bytes),collection,debug,true) {}
MotorSession::MotorSession(std::shared_ptr<const robot_sim::Module> program, bool collection, bool debug, bool jit,bool fleet)
    : impl(std::make_unique<Impl>(std::move(program),collection,debug,jit,fleet)) {}
MotorSession::~MotorSession() = default;
uint64_t MotorSession::instructions() const { return impl->instructions; }
uint64_t MotorSession::native_instructions() const { return impl->native_instructions; }
std::string MotorSession::request(const std::string& line) { return impl->run(line); }


MotorOutput MotorSession::step(int left,int right,const DeviceFrames& frames,robot_sim::VmProbe* probe) {
    for (size_t i=0;i<frames.size();i++) {
        if (frames[i].empty()) continue;
        const auto device=collection_devices[i];
        if (frames[i].size()!=device.size) throw std::invalid_argument("invalid device frame");
        impl->simulator.publish_i2c(impl->robot,uint8_t(device.address),frames[i]);
    }
    return impl->advance(left,right,probe);
}

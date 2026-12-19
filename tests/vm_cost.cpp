#include "../motor_session.hpp"
#include "robot_sim/vm.hpp"
#include <chrono>
#include <fstream>
#include <iostream>
#include <stdexcept>
using Clock=std::chrono::steady_clock;
uint64_t ns(Clock::time_point from) {
    return std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now()-from).count();
}
int main(int argc,char** argv) {
    if (argc!=2) return 2;
    std::ifstream input(argv[1],std::ios::binary);
    std::vector<uint8_t> bytes{std::istreambuf_iterator<char>(input),{}};
    auto module=robot_sim::validate(bytes);
    constexpr int ticks=6000;
    uint64_t clock_ns=0;
    for (int i=0;i<100000;++i) clock_ns+=ns(Clock::now());
    uint64_t expected=0;
    const DeviceFrames frames{};
    for (int path:{0,1,2}) for (bool instrument:{false,true}) {
        MotorSession vm(module,false,false,path!=0,path==2);
        for (int i=0;i<120;++i) vm.step(1000,1000,frames);
        const auto before=vm.instructions(), native=vm.native_instructions();
        robot_sim::VmProbe probe;
        uint64_t digest=1;
        auto start=Clock::now();
        for (int i=0;i<ticks;++i) {
            auto output=vm.step(i%240<120?1000:-1000,600,frames,instrument?&probe:nullptr);
            if (output.finished || output.stopped) throw std::runtime_error("unexpected stop");
            digest=(digest*31+output.left)*31+output.right;
        }
        const auto elapsed=ns(start);
        if (expected && expected!=digest) throw std::runtime_error("motor divergence");
        expected=digest;
        std::cout<<"{\"path\":"<<path<<",\"probe\":"<<instrument<<",\"ticks\":"<<ticks
                 <<",\"elapsed_ns\":"<<elapsed<<",\"instructions\":"<<vm.instructions()-before
                 <<",\"native\":"<<vm.native_instructions()-native<<",\"clock_ns\":"<<clock_ns/100000.
                 <<",\"run_ns\":"<<probe.run_ns<<",\"blocks\":"<<probe.blocks<<",\"block_ns\":"<<probe.block_ns
                 <<",\"memory_ops\":"<<probe.memory_ops<<",\"mmio\":"<<probe.mmio<<",\"mmio_ns\":"<<probe.mmio_ns
                 <<",\"digest\":\""<<digest<<"\"}\n";
    }
}

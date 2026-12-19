#include "fleet.hpp"
#include "robot_sim/vm.hpp"
#include <fstream>
#include <iostream>
#include <stdexcept>
using namespace bot;
std::vector<uint8_t> load(const char* path) {
    std::ifstream f(path,std::ios::binary);
    if (!f) throw std::runtime_error(path);
    return {std::istreambuf_iterator<char>(f),{}};
}
void check_boundaries(const std::vector<uint8_t>& code) {
    using namespace robot_sim;
    auto module=validate(code);
    Vm fast(module,1,ExecutionMode::fleet),reference(module,1);
    for (auto* vm:{&fast,&reference}) {
        vm->bus().configure(ControllerConfig{.protocol=Protocol::i2c,.dma_max_bytes=64,.bytes_per_second=1000000});
        vm->bus().attach_i2c(0x32,{std::vector<uint8_t>(22)});
        for (int a:{0x30,0x31}) vm->bus().attach_i2c(a,{std::vector<uint8_t>(5),true});
    }
    VmProbe probe;
    for (unsigned i=0;i<240;++i) {
        const uint64_t budget=i<34 ? i : (i%2?1667:1666);
        const uint64_t duration=i%5 ? 16666666+i%2 : i%7;
        const auto a=fast.run_timed(budget,duration,i%2?&probe:nullptr);
        const auto b=reference.run_timed(budget,duration);
        if (a!=b || fast.checksum()!=reference.checksum() ||
            fast.native_instructions()!=reference.native_instructions() ||
            fast.bus().serial_time()!=reference.bus().serial_time())
            throw std::runtime_error("fleet clock or execution state divergence");
    }
    if (!probe.mmio) throw std::runtime_error("missing MMIO sample");
}
void compare_fleets(char** argv) {
    Fleet serial, parallel;
    if (!serial.configure_vm(1,false) || parallel.configure_vm(65,true) ||
        !parallel.configure_vm(4,true)) throw std::runtime_error("worker configuration");
    const auto drive=load(argv[2]);
    check_boundaries(drive);
    for (auto* fleet:{&serial,&parallel}) {
        fleet->add(1,load(argv[1]),{},true);
        fleet->add(2,load(argv[3]),{10,0},true);
        fleet->add(3,load(argv[4]),{20,0},false);
        for (int id=4;id<=40;++id)
            fleet->add(id,drive,{id*3.,30},false);
        if (fleet->configure_vm(1,true)) throw std::runtime_error("changed running fleet");
    }
    for (int tick=0;tick<120;++tick) {
        for (auto* fleet:{&serial,&parallel}) {
            if (tick==60) fleet->add(41,drive,{130,30},false);
            for (int id=4;id<=40;++id)
                fleet->input(id,1000,(id+tick/15)%2 ? 600 : -600);
            fleet->advance();
        }
        const auto a=serial.snapshots(), b=parallel.snapshots();
        if (a.size()!=size_t(40+(tick>=60)) || b.size()!=a.size() || !b[1].finished ||
            b[2].error.find("robot 3 tick 0")==std::string::npos)
            throw std::runtime_error("mixed fleet fault isolation");
        for (size_t i=0;i<a.size();++i) {
            const auto& x=a[i]; const auto& y=b[i];
            if (x.id!=y.id || x.pose.tick!=y.pose.tick || x.pose.x!=y.pose.x ||
                x.pose.y!=y.pose.y || x.pose.z!=y.pose.z || x.pose.yaw!=y.pose.yaw ||
                x.pose.left!=y.pose.left || x.pose.right!=y.pose.right ||
                x.grip!=y.grip || x.reason!=y.reason || x.delivered!=y.delivered ||
                x.status!=y.status || x.action!=y.action || x.track!=y.track ||
                x.held!=y.held || x.finished!=y.finished || x.error!=y.error ||
                (i!=2 && !y.error.empty())) throw std::runtime_error("parallel fleet divergence");
        }
    }
    const auto [total,native]=parallel.instruction_counts();
    if (serial.workers()!=1 || serial.instruction_counts().second ||
        serial.instruction_counts().first!=total || !total)
        throw std::runtime_error("VM instruction mismatch");
    std::cout<<"fleet workers="<<parallel.workers()<<" native="<<native<<"/"<<total<<"\n";
}
int main(int argc,char** argv) {
    if (argc!=5) return 2;
    compare_fleets(argv);
    MotorSession latch(load(argv[3]),true,false);
    auto result=latch.step(0,0,{});
    if (result.action!=1 || result.track!=17 || result.status!=5 || !result.finished) return 3;
    std::cout<<"actuator latch verified\n";
    for (int layout:{1,2}) {
        Fleet f;
        f.yard(layout);
        f.add(1,load(argv[1]),{},true);
        f.add(2,load(argv[2]),{20,0},false);
        f.add(3,load(argv[4]),{-20,0},false);
        f.input(2,1000,1000);
        for (int i=0;i<6900;i++) {
            f.advance();
            auto rows=f.snapshots();
            if (rows.size()!=3 || rows[2].error.find("robot 3 tick 0")==std::string::npos || rows[0].pose.tick!=rows[1].pose.tick) return 4;
            auto& r=rows[0];
            if (r.action || i%500==0 || r.finished || !r.error.empty())
                std::cout<<layout<<" "<<i<<" "<<r.pose.x<<" "<<r.pose.z<<" grip "<<r.grip<<" "<<r.status<<" "<<r.error<<"\n";
            if (!r.error.empty() || !rows[1].error.empty()) return 5;
            if (r.finished) break;
        }
        auto rows=f.snapshots();
        if (rows[0].delivered!=1 || !rows[0].finished || rows[1].pose.z>=-1) return 6;
    }
}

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
namespace bot {
struct FleetDeviceTest {
    static void noise(const std::vector<uint8_t>& drive) {
        Fleet f;
        f.add(1,drive,{},false);
        f.box(20,{{-.15,-6.15},{.15,-5.85}},.5,1,1);
        auto& robot=f.robots.at(1);
        const auto clean=f.sample(1,robot);
        if (!f.sensor_noise(1,42)) throw std::runtime_error("sensor setup");
        const auto noisy=f.sample(1,robot);
        if (noisy!=f.sample(1,robot) || clean[0]==noisy[0] || clean[1]==noisy[1] ||
            clean[4]==noisy[4] || noisy[2][22]!=1 ||
            std::equal(clean[2].begin()+27,clean[2].begin()+33,noisy[2].begin()+27))
            throw std::runtime_error("sensor noise or repeatability");
        f.input(1,1000,1000);
        for (int i=0;i<180;++i) f.advance();
        const auto actual=f.snapshots()[0].pose;
        const auto estimate=f.localization(1);
        if (actual.z>=-2 || robot.drift.dot(robot.drift)<1e-10 ||
            estimate.yaw==actual.yaw || estimate.z==actual.z)
            throw std::runtime_error("missing odometry drift");
        f.sensor_noise(1,0);
        if (f.localization(1).z!=actual.z || f.localization(1).yaw!=actual.yaw)
            throw std::runtime_error("disabled noise");
    }
    static void moving(const std::vector<uint8_t>& drive,bool up) {
        Fleet f;
        const double start=up ? 0 : .32;
        f.box(10,{{-2,-.5},{2,2}},.2,0,0,start-.2);
        f.box(11,{{-2,-4},{2,-.5}},.2,0,0,-.04);
        f.add(1,drive,{},false,start,.32,.18);
        f.input(1,1000,1000);
        for (int i=0;i<60;++i) f.advance();
        const auto pose=f.snapshots()[0].pose;
        if (std::abs(pose.y-.16)>1e-6 || pose.left<=0)
            throw std::runtime_error("failed to cross test step in motion");
        const Box target{{-.1,pose.z-1.3},{.1,pose.z-1.1}};
        f.box(20,target,.38,2,1,3.36);
        f.box(21,target,.38,1,1,.16);
        auto& robot=f.robots.at(1);
        auto frames=f.sample(1,robot);
        auto read=[](const auto& frame,int i){return frame.at(i)+256*frame.at(i+1);};
        if (read(frames[0],14)!=1100 || read(frames[1],83)!=1100 ||
            frames[2][22]!=1 || frames[2][25]!=1 || read(frames[2],31)!=190 ||
            !frames[3][3] || read(frames[3],16)!=read(frames[2],23))
            throw std::runtime_error("stale sensor height on stairs");
        robot.output.action=1;
        robot.output.track=read(frames[2],23);
        f.apply(1,robot);
        if (robot.held!=21 || !f.resources().at(20).available)
            throw std::runtime_error("incorrect moving pickup");
    }
    static void check(const std::vector<uint8_t>& code,double base) {
        Fleet f;
        f.add(1,code,{},true,base);
        const Box target{{-.2,-1.4},{.2,-1.0}};
        f.box(20,target,.5,2,1,3.2-base);
        auto& robot=f.robots.at(1);
        auto read=[](const auto& frame,int i){return frame.at(i)+256*frame.at(i+1);};
        auto frames=f.sample(1,robot);
        if (f.snapshots()[0].pose.y!=base || read(frames[0],14)!=8000 ||
            read(frames[1],83)!=0 || frames[2][22] || frames[3][3])
            throw std::runtime_error("other floor leaked into device frame");

        f.box(21,target,.5,1,1,base);
        frames=f.sample(1,robot);
        if (read(frames[0],14)!=1000 || read(frames[1],83)!=1000 ||
            frames[2][22]!=1 || frames[2][25]!=1 || read(frames[2],31)!=250 ||
            !frames[3][3] || read(frames[3],16)!=read(frames[2],23))
            throw std::runtime_error("same floor device frame mismatch");

        // Simulate a still-valid track from a different elevation.
        robot.tracks[20]={42,0};
        robot.output.action=1;
        robot.output.track=42;
        f.apply(1,robot);
        if (robot.held || !f.resources().at(20).available || !robot.reason)
            throw std::runtime_error("cross-floor pickup via stale track");

        Fleet live;
        live.add(1,code,{},true,base);
        live.box(20,target,.5,2,1,3.2-base);
        live.box(21,target,.5,1,1,base);
        for (int i=0;i<1200 && !live.snapshots()[0].finished;++i) live.advance();
        auto row=live.snapshots()[0];
        if (!row.error.empty() || row.delivered!=1 || !live.resources().at(20).available ||
            live.resources().at(21).available)
            throw std::runtime_error("WASM floor collection failed: "+row.error);
        std::cout<<"floor "<<base<<" range, scan, recognition and collection passed\n";
    }
};
}
int main(int argc,char** argv) {
    if (argc!=5) return 2;
    for (double base:{0.,3.2}) FleetDeviceTest::check(load(argv[1]),base);
    for (bool up:{false,true}) FleetDeviceTest::moving(load(argv[2]),up);
    FleetDeviceTest::noise(load(argv[2]));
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

// Measure independent drive.wasm sessions without Godot or collision handling.
#include "../motor_session.hpp"
#include <algorithm>
#include <barrier>
#include <chrono>
#include <fstream>
#include <iostream>
#include <iterator>
#include <numeric>
#include <stdexcept>
#include <thread>

namespace {
constexpr int ticks = 240;
using Clock = std::chrono::steady_clock;

bool same(const MotorOutput& a, const MotorOutput& b) {
    return a.left==b.left && a.right==b.right && a.action==b.action &&
        a.track==b.track && a.status==b.status && a.finished==b.finished && a.stopped==b.stopped;
}

void measure(const std::vector<uint8_t>& bytes, int count, int workers,
             std::vector<MotorOutput>& reference) {
    std::vector<std::unique_ptr<MotorSession>> sessions;
    for (int i=0; i<count; ++i)
        sessions.push_back(std::make_unique<MotorSession>(bytes,false,false));
    std::vector<MotorOutput> outputs(count*ticks);
    std::vector<double> times(ticks);
    std::barrier sync(workers);
    auto run = [&](int worker) {
        for (int tick=0; tick<ticks; ++tick) {
            Clock::time_point begin;
            if (!worker) begin=Clock::now();
            if (workers>1) sync.arrive_and_wait();
            for (int i=count*worker/workers; i<count*(worker+1)/workers; ++i) {
                const int rpm = i<count/2 ? -1000 : 1000;
                outputs[tick*count+i]=sessions[i]->step(rpm,rpm,{});
            }
            if (workers>1) sync.arrive_and_wait();
            if (!worker) times[tick]=std::chrono::duration<double,std::milli>(Clock::now()-begin).count();
        }
    };
    std::vector<std::thread> pool;
    for (int i=1; i<workers; ++i) pool.emplace_back(run,i);
    run(0);
    for (auto& thread:pool) thread.join();
    if (reference.empty()) {
        for (int i=0; i<count; ++i) {
            const auto& m=outputs[(ticks-1)*count+i];
            if (!m.left || !m.right || m.finished || m.stopped)
                throw std::runtime_error("inactive session");
        }
        reference=std::move(outputs);
    } else if (!std::equal(outputs.begin(),outputs.end(),reference.begin(),same)) {
        throw std::runtime_error("output changed with worker count");
    }
    std::sort(times.begin(),times.end());
    std::cout << count << ',' << workers << ','
              << std::accumulate(times.begin(),times.end(),0.)/ticks << ','
              << times[ticks*95/100-1] << ',' << times[(ticks*99+99)/100-1] << std::endl;
}
}

int main(int argc,char** argv) {
    if (argc!=2) return 1;
    std::ifstream in(argv[1],std::ios::binary);
    std::vector<uint8_t> bytes{std::istreambuf_iterator<char>(in),{}};
    if (bytes.empty()) return 1;
    std::cout << "robots,workers,mean_ms,p95_ms,p99_ms" << std::endl;
    for (int count:{512,1024}) {
        std::vector<MotorOutput> reference;
        for (int workers:{1,2,4,8}) measure(bytes,count,workers,reference);
    }
}

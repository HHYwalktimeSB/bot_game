#pragma once
#include "cache.hpp"
#include "motion.hpp"
#include "../motor_session.hpp"
#include "robot_sim/worker_pool.hpp"
#include <exception>
#include <string>

namespace bot {
struct Item {
    Vec center;
    double y, mass;
    int category;
    bool available=true;
};
struct Track { unsigned number=0; uint64_t seen=0; };
struct RobotState {
    Id id;
    Snapshot pose;
    unsigned grip, reason, delivered, status, action, track;
    Id held;
    bool finished;
    std::string error;
};
class Fleet {
    friend struct FleetDeviceTest;
    struct Robot {
        std::unique_ptr<MotorSession> vm;
        Motion motion;
        Vec home;
        double home_y=0;
        uint32_t noise_seed=0;
        Vec last_position{}, drift{};
        double heading_bias=0;
        std::map<Id,Track> tracks;
        unsigned next=1, grip=0, reason=0, delivered=0;
        Id held=0;
        bool collecting;
        int left=0,right=0;
        MotorOutput output;
        std::string error;
    };
    struct Job {
        Id id;
        Robot* robot;
        DeviceFrames frames;
        MotorOutput result;
        std::exception_ptr failure;
    };
    World owned;
    World& world;
    std::map<Id,Building> geometry;
    std::map<Id,Robot> robots;
    // Identical programs share immutable code and the module's synchronized JIT cache.
    std::map<std::vector<uint8_t>,std::shared_ptr<const robot_sim::Module>> programs;
    std::vector<Job> jobs;
    // Map nodes keep stable addresses when another robot joins.
    std::map<Id,Motion*> motor_index;
    bool optimized=true;
    std::unique_ptr<robot_sim::WorkerPool> pool;
    unsigned requested_workers=0, last_workers=1;
    bool allow_jit=true;
    std::map<Id,Item> items;
    uint64_t tick=0;
    DeviceFrames sample(Id id,Robot& robot);
    int contact(Id id,Id item) const;
    void apply(Id id,Robot& robot);
public:
    Fleet():world(owned) {}
    explicit Fleet(World& source):world(source) {}
    Fleet(const Fleet&)=delete;
    Fleet& operator=(const Fleet&)=delete;
    bool configure_vm(unsigned workers, bool jit,bool fast=true);
    unsigned workers() const { return last_workers; }
    std::pair<uint64_t,uint64_t> instruction_counts() const;
    const auto& shapes() const { return geometry; }
    void add(Id id,const std::vector<uint8_t>& bytes,Vec home,bool collect,double bottom=0,double radius=.8,double step_height=0);
    bool sensor_noise(Id id,uint32_t seed);
    Snapshot localization(Id id) const;
    void input(Id id,int left,int right);
    void box(Id id,Box area,double height,int category=0,double mass=0,double bottom=0);
    void yard(int layout);
    void advance(Passenger* player = nullptr);
    std::vector<Vec> positions() const;
    std::vector<RobotState> snapshots() const;
    // Only the most recent step, preserving the device sampling cadence.
    std::vector<uint8_t> resource_frame(Id id) const {
        for (const auto& job:jobs)
            if (job.id==id && job.robot->collecting && !job.failure) return job.frames[2];
        return {};
    }
    const auto& resources() const { return items; }
    uint64_t time() const { return tick; }
};
}

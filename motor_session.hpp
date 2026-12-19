#pragma once
#include <memory>
#include <array>
#include <string>
#include <vector>
#include <cstdint>

namespace robot_sim { struct Module; struct VmProbe; }

using DeviceFrames = std::array<std::vector<uint8_t>,5>;
struct MotorOutput {
    int left=0,right=0;
    unsigned action=0,track=0,status=0;
    bool finished=false,stopped=false;
};

class MotorSession {
    struct Impl;
    std::unique_ptr<Impl> impl;
public:
    MotorSession(const std::vector<uint8_t>& bytes, bool collection, bool debug);
    MotorSession(std::shared_ptr<const robot_sim::Module> program, bool collection, bool debug, bool jit, bool fleet=false);
    ~MotorSession();
    uint64_t instructions() const;
    uint64_t native_instructions() const;
    MotorOutput step(int left,int right,const DeviceFrames& frames,robot_sim::VmProbe* probe=nullptr);
    std::string request(const std::string& line);
};

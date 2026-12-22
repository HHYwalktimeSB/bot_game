#include "fleet.hpp"
#include "robot_sim/vm.hpp"
#include <algorithm>
#include <cmath>
#include <stdexcept>
#include <tuple>

namespace bot {
namespace {
using Frame=std::vector<uint8_t>;
void put(Frame& f,int offset,int64_t value,int size=2) {
    for(int i=0;i<size;i++) f[offset+i]=uint8_t(uint64_t(value)>>(8*i));
}
int mm(double meters) { return int(std::clamp(std::round(meters*1000),-32768.,32767.)); }
Vec forward(double yaw) { return {-std::sin(yaw),-std::cos(yaw)}; }
Vec local(const Body& b,Vec p) {
    auto f=forward(b.yaw),d=p-b.pos;
    return {f.dot(d),Vec{f.z,-f.x}.dot(d)};
}
// Counter-based samples keep the reading independent of poll frequency.
double jitter(uint32_t seed,uint64_t tick,uint32_t channel) {
    if (!seed) return 0;
    uint32_t x=seed+uint32_t(tick)*0x9e3779b9u+channel*0x85ebca6bu;
    x=(x^(x>>16))*0x7feb352du;
    x=(x^(x>>15))*0x846ca68bu;
    return double(x^(x>>16))/2147483648.-1.;
}
constexpr int periods[]={3,12,30,6,1};
constexpr int sizes[]={16,145,183,22,22};
}
bool Fleet::configure_vm(unsigned workers,bool jit,bool fast) {
    if (!robots.empty() || workers>64) return false;
    requested_workers=workers;
    allow_jit=jit;
    optimized=fast;
    return true;
}
std::pair<uint64_t,uint64_t> Fleet::instruction_counts() const {
    uint64_t total=0, native=0;
    for (const auto& [id,r]:robots) {
        total+=r.vm->instructions();
        native+=r.vm->native_instructions();
    }
    return {total,native};
}
void Fleet::add(Id id,const std::vector<uint8_t>& bytes,Vec home,bool collect,double bottom,double radius,double step_height) {
    if (!(radius>1e-4 && radius<=8 && step_height>=0 && step_height<1))
        throw std::invalid_argument("invalid chassis");
    if (!std::isfinite(bottom) || std::abs(bottom)>1e7) throw std::invalid_argument("invalid robot height");
    if (bytes.empty() || bytes.size()>1048576) throw std::invalid_argument("invalid WASM size");
    Robot r{};
    auto it=programs.find(bytes);
    auto program=it==programs.end() ? robot_sim::validate(bytes) : it->second;
    r.vm=std::make_unique<MotorSession>(program,collect,false,allow_jit,optimized);
    r.home=home;
    r.home_y=bottom;
    r.collecting=collect;
    Body body{home};
    body.vertical={bottom,bottom+1};
    body.shape.front().radius=radius;
    body.step_height=step_height;
    world.add(id,body);
    if (it==programs.end()) programs.emplace(bytes,std::move(program));
    auto node=robots.emplace(id,std::move(r)).first;
    if (optimized) motor_index.emplace(id,&node->second.motion);
}
bool Fleet::sensor_noise(Id id,uint32_t seed) {
    auto it=robots.find(id);
    if (it==robots.end()) return false;
    auto& r=it->second;
    r.noise_seed=seed;
    r.last_position=world.body(id).pos;
    r.drift={};
    r.heading_bias=0;
    return true;
}

Snapshot Fleet::localization(Id id) const {
    const auto& r=robots.at(id);
    const auto& b=world.body(id);
    auto noise=[&](unsigned channel){return jitter(r.noise_seed,tick,channel);};
    Snapshot p{};
    p.tick=tick;
    p.x=b.pos.x+r.drift.x+.001*noise(1);
    p.z=b.pos.z+r.drift.z+.001*noise(2);
    p.y=b.vertical.bottom+.003*noise(3);
    p.yaw=b.yaw+r.heading_bias+.0015*noise(4);
    return p;
}

void Fleet::input(Id id,int left,int right) {
    auto& r=robots.at(id);
    r.left=std::clamp(left,-1000,1000);
    r.right=std::clamp(right,-1000,1000);
}
void Fleet::box(Id id,Box area,double height,int category,double mass,double bottom) {
    if (!std::isfinite(bottom) || !std::isfinite(height) || height<=0 || std::abs(bottom)>1e7)
        throw std::invalid_argument("invalid box elevation");
    world.wall(id,area,{bottom,bottom+height});
    geometry[id]={id,area,height,bottom};
    if (category) items[id]={(area.lo+area.hi)*.5,bottom+height*.5,mass,category};
}
void Fleet::yard(int layout) {
    if (layout==0) {
        box(101,{{-1.5,-5.325},{1.5,-4.675}},1.3);
        box(102,{{-4.55,-3.5},{-3.45,-.5}},1);
        box(103,{{3.5,-7.25},{4.5,-4.75}},1);
        return;
    }
    if (layout!=1 && layout!=2) throw std::invalid_argument("unknown yard");
    double s=layout==1?1:-1,offset=layout==1?0:.5;
    auto obstacle=[&](Id id,double x,double z,double width,double depth,int kind=0,double kg=0) {
        Vec p{x*s,z-3},half{width*.5,depth*.5};
        box(id,{p-half,p+half},kind?.5:.9,kind,kg);
    };
    obstacle(101,.05,-2.6+offset,.9,1.25+offset);
    obstacle(102,3.5,-2.6+offset,.4,1.35);
    obstacle(103,1.2,-5.2+offset,.42,.42,1,2);
    obstacle(104,4.5,-5.9,.42,.42,2,3);
    obstacle(105,-3,-6.1,.42,.42,3,2.5);
    obstacle(106,-3,-4.6,2.5,.45);
}
int Fleet::contact(Id id,Id item) const {
    auto& b=world.body(id);
    auto& obj=items.at(item);
    auto q=local(b,obj.center);
    if (q.x<.9 || std::hypot(q.x-.9,q.z)>.6) return 1;
    if (std::abs(q.z)>.23) return 2;
    auto origin=b.pos+forward(b.yaw)*.9;
    if (world.cast(origin,obj.center-origin,0,id,{b.vertical.bottom+.24,b.vertical.bottom+.31}).id!=item) return 3;
    return obj.mass>5 ? 5 : 0;
}

DeviceFrames Fleet::sample(Id id,Robot& r) {
    DeviceFrames frames;
    const auto& b=world.body(id);
    const double base=b.vertical.bottom;
    const Span camera{base+.25,base+.48};
    const auto pose=localization(id);
    unsigned beam=10;
    auto range=[&](double angle,double distance) {
        auto h=world.cast(b.pos,forward(b.yaw+angle)*distance,0,id,{base+.34,base+.35});
        const double error=.01*jitter(r.noise_seed,tick,beam++);
        return !h.id ? 0 : h.time==0 ? -1 : std::max(1,mm(std::min(distance,distance*h.time+error)));
    };
    // Empty entries leave the last device registers untouched.
    for(int i=0;i<5;i++) {
        if (tick%periods[i]) continue;
        auto& f=frames[i];
        f.resize(sizes[i]);
        f[0]=1; f[1]=uint8_t(i+1);
        put(f,4,sizes[i]); put(f,6,tick/periods[i]+1,4); put(f,10,tick,4);
        if (i==1 || i==2 || i==4) {
            put(f,14,mm(r.home.z-pose.z)); put(f,16,mm(r.home.x-pose.x));
            put(f,18,std::lround(std::cos(pose.yaw)*10000));
            put(f,20,std::lround(std::sin(pose.yaw)*10000));
        }
        if (i==0) {
            int d=range(0,8);
            f[2]=d<0?3:d==0;
            put(f,14,d==0?8000:std::max(0,d));
        } else if (i==1) {
            f[22]=61;
            for(int j=0;j<61;j++)
                put(f,23+j*2,std::max(0,range((j-30)*3.141592653589793/60,12)));
        } else if (i==2) {
            std::erase_if(r.tracks,[this](const auto& t){return tick-t.second.seen>=90;});
            std::vector<std::tuple<double,unsigned,Id>> seen;
            for(auto key:world.nearby(b.pos,10,id,camera)) {
                if (!items.count(key)) continue;
                const auto& obj=items.at(key);
                auto q=local(b,obj.center);
                double d=q.dot(q)+(obj.y-base)*(obj.y-base);
                if (d>100 || q.x<=0 || std::abs(q.z)>q.x) continue;
                if (world.cast(b.pos,obj.center-b.pos,0,id,camera).id!=key) continue;
                auto& track=r.tracks[key];
                if (!track.number) { track.number=r.next; r.next=r.next%65535+1; }
                track.seen=tick;
                seen.emplace_back(d,track.number,key);
            }
            std::sort(seen.begin(),seen.end());
            f[3]=seen.size()>16;
            f[22]=uint8_t(std::min<size_t>(seen.size(),16));
            for(int j=0;j<f[22];j++) {
                auto [d,number,key]=seen[j];
                const auto& obj=items.at(key);
                auto q=local(b,obj.center);
                int start=23+10*j;
                put(f,start,number); f[start+2]=uint8_t(obj.category); f[start+3]=100;
                auto noise=[&](unsigned axis){return .012*jitter(r.noise_seed,tick,100+3*j+axis);};
                put(f,start+4,mm(q.x+noise(0))); put(f,start+6,mm(q.z+noise(1)));
                put(f,start+8,mm(obj.y-base+noise(2)));
            }
        } else if (i==3) {
            f[14]=uint8_t(r.grip); f[15]=uint8_t(r.reason);
            double nearest=1e9;
            for (auto key:world.nearby(b.pos,1.6,id,{base+.24,base+.31})) {
                if (!items.count(key) || contact(id,key)) continue;
                auto q=local(b,items.at(key).center);
                if (q.dot(q)>=nearest) continue;
                nearest=q.dot(q);
                f[3]=1;
                auto it=r.tracks.find(key);
                put(f,16,it!=r.tracks.end() && tick-it->second.seen<90 ? it->second.number : 0);
                put(f,18,mm(q.x-.9)); put(f,20,mm(q.z));
            }
        }
    }
    return frames;
}

void Fleet::apply(Id id,Robot& r) {
    if (r.output.action==1 && !r.held) {
        r.reason=4;
        for (auto& [key,t]:r.tracks) {
            if (t.number!=r.output.track || tick-t.seen>=90 || !items.at(key).available) continue;
            r.reason=contact(id,key);
            if (!r.reason) {
                r.held=key;
                items.at(key).available=false;
                world.remove_wall(key);
                r.grip=2;
                return;
            }
            break;
        }
        r.grip=4;
    } else if (r.output.action==2 && r.held) {
        auto d=world.body(id).pos-r.home;
        if (d.dot(d)>.65*.65 || std::abs(world.body(id).vertical.bottom-r.home_y)>.18) { r.grip=4; r.reason=1; return; }
        r.held=0; r.grip=3; r.reason=0; ++r.delivered;
    }
}
void Fleet::advance(Passenger* player) {
    auto& prof=world.profile;
    prof.mark(prof.controller);
    std::map<Id,Motion*> motors;
    std::set<Id> halted;
    // Freeze sensor inputs on the owner thread before any session runs.
    if (!optimized) jobs.clear();
    jobs.reserve(robots.size());
    size_t active=0;
    for (auto& [id,r]:robots) {
        if (!optimized) motors[id]=&r.motion;
        if (r.output.finished || !r.error.empty()) { halted.insert(id); r.output.action=0; continue; }
        if (active==jobs.size()) jobs.push_back({id,&r});
        auto& job=jobs[active++];
        if (job.robot!=&r) job=Job{id,&r};
        job.failure=nullptr;
        if (r.collecting) {
            prof.mark(prof.vm);
            try { job.frames=sample(id,r); }
            catch (...) { job.failure=std::current_exception(); }
            prof.mark(prof.sensors);
        }
    }
    jobs.resize(active);
    auto execute = [&](size_t i) noexcept {
        auto& job=jobs[i];
        if (job.failure) return;
        auto& r=*job.robot;
        try {
            job.result=r.vm->step(r.left,r.right,job.frames);
        } catch (...) { job.failure=std::current_exception(); }
    };
    // Zero selects automatic sizing. Small fleets avoid thread wakeups.
    last_workers=1;
    if (jobs.size()>1 && (requested_workers ? requested_workers>1 : jobs.size()>=16)) {
        if (!pool) {
            const auto count=requested_workers ? requested_workers :
                std::clamp(std::thread::hardware_concurrency(),1u,8u);
            pool=std::make_unique<robot_sim::WorkerPool>(count);
        }
        last_workers=pool->size();
        if (!prof.enabled) pool->parallel_for(jobs.size(),execute,nullptr,optimized);
        else {
            robot_sim::WorkerPool::Trace trace;
            pool->parallel_for(jobs.size(),execute,&trace,optimized);
            auto us=[](auto d){ return std::chrono::duration<double,std::micro>(d).count(); };
            auto last=trace.spans[0].end;
            for (unsigned i=0;i<last_workers;++i) {
                const auto& span=trace.spans[i];
                last=std::max(last,span.end);
                prof.vm_start_max=std::max(prof.vm_start_max,us(span.begin-trace.launch));
                prof.vm_span_mean+=us(span.end-span.begin)/last_workers;
            }
            // Time from finishing local work to the last participant finishing.
            // This overlaps other threads' execution and is not additive.
            for (unsigned i=0;i<last_workers;++i)
                prof.vm_tail_mean+=us(last-trace.spans[i].end)/last_workers;
            prof.vm_batch=us(trace.joined-trace.launch);
            prof.vm_owner_wait=us(trace.joined-trace.spans[0].end);
            prof.vm_join=us(trace.joined-last);
        }
    } else {
        const auto start=prof.enabled ? StepProfile::Clock::now() : StepProfile::Clock::time_point{};
        for (size_t i=0;i<jobs.size();++i) execute(i);
        if (prof.enabled) prof.vm_span_mean=prof.vm_batch=
            std::chrono::duration<double,std::micro>(StepProfile::Clock::now()-start).count();
    }
    // The barrier above precedes all motor, world and tool mutations.
    for (const auto& job:jobs) {
        auto& r=*job.robot;
        const Id id=job.id;
        try {
            if (job.failure) std::rethrow_exception(job.failure);
            r.output=job.result;
            r.motion.command(r.output.left,r.output.right);
            if (r.output.finished) halted.insert(id);
        } catch(const std::exception& e) {
            r.error="robot "+std::to_string(id)+" tick "+std::to_string(tick)+": "+e.what();
            r.output={};
            halted.insert(id);
        }
    }
    prof.mark(prof.vm);
    world.drive(optimized ? motor_index : motors,halted,player);
    prof.mark(prof.drive);
    for (auto& [id,r]:robots) if (r.noise_seed) {
        // Wheel scale and heading bias accumulate with actual travel, not elapsed time.
        const Vec pos=world.body(id).pos, d=pos-r.last_position;
        r.last_position=pos;
        const double scale=.0015*jitter(r.noise_seed,0,5);
        r.heading_bias+=.00018*jitter(r.noise_seed,0,6)*std::hypot(d.x,d.z);
        r.drift=r.drift+d*scale+Vec{d.z,-d.x}*r.heading_bias;
    }
    // All sensors saw the same pre-step geometry. Stable ID breaks tool ties.
    for (auto& [id,r]:robots) if (r.collecting && r.output.action) apply(id,r);
    ++tick;
    prof.mark(prof.tools);
}
std::vector<Vec> Fleet::positions() const {
    std::vector<Vec> result;
    result.reserve(robots.size());
    for (const auto& entry:robots) result.push_back(world.body(entry.first).pos);
    return result;
}
std::vector<RobotState> Fleet::snapshots() const {
    std::vector<RobotState> result;
    for (auto& [id,r]:robots) {
        auto pose=r.motion.state();
        const auto& body=world.body(id);
        pose.y=body.vertical.bottom;
        pose.x=body.pos.x;
        pose.z=body.pos.z;
        pose.tick=tick;
        result.push_back({id,pose,r.grip,r.reason,r.delivered,r.output.status,r.output.action,
                          r.output.track,r.held,r.output.finished,r.error});
    }
    return result;
}
}


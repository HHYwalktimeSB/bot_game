#include "world.hpp"
#include <stdexcept>
#include "../motor_session.hpp"
#include "motion.hpp"
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/godot.hpp>

using namespace godot;
void register_terrain_space();
void register_generator();
void register_death_journal();

class RobotVM : public RefCounted {
    GDCLASS(RobotVM, RefCounted)
    std::unique_ptr<MotorSession> session;

public:
    String start(const PackedByteArray& bytes, bool collection, bool debug) {
        session.reset();
        if (bytes.is_empty() || bytes.size() > 1024 * 1024)
            return "WASM file must be between 1 byte and 1 MiB";
        try {
            session = std::make_unique<MotorSession>(
                std::vector<uint8_t>(bytes.ptr(), bytes.ptr() + bytes.size()), collection, debug);
            return {};
        } catch (const std::exception& error) {
            return String::utf8(error.what());
        }
    }

    String request(const String& line) {
        if (!session) return "error VM not running";
        try {
            return String::utf8(session->request(line.utf8().get_data()).c_str());
        } catch (const std::exception& error) {
            session.reset();
            return String("error ") + String::utf8(error.what());
        }
    }

protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("start", "bytes", "collection", "debug"), &RobotVM::start);
        ClassDB::bind_method(D_METHOD("request", "line"), &RobotVM::request);
    }
};

class FlatMotion : public RefCounted {
    GDCLASS(FlatMotion, RefCounted)
    bot::Motion motion;
    bot::World world;
    std::map<bot::Id,bot::Motion> others;
    std::map<bot::Id,bot::Motion*> motors;
    void setup(bool push) {
        world = bot::World(push);
        bot::Body player;
        player.capacity = 2;
        world.add(1,player);
        motors[1] = &motion;
    }

public:
    void command(double l, double r) { motion.command(l, r); }
    FlatMotion() { setup(false); }
    bool configure_push(bool enabled) {
        if (get_tick() || motors.size() > 1 || has_walls) return false;
        setup(enabled);
        return true;
    }
    bool has_walls = false;
    bool remove_wall(int64_t id) { return world.remove_wall(id); }
    bool add_wall(int64_t id, Rect2 area) {
        const auto lo = area.position, hi = area.get_end();
        if (!lo.is_finite() || !hi.is_finite() || !area.has_area()) return false;
        try {
            world.wall(id,{{lo.x,lo.y},{hi.x,hi.y}});
            has_walls = true;
            return true;
        } catch (const std::invalid_argument&) { return false; }
    }
    bool add_robot(int64_t id, Vector2 pos, double mass) {
        if (!pos.is_finite() || !(mass > 0)) return false;
        try {
            world.add(id,{{pos.x,pos.y},0,mass,2});
            motors[id] = &others[id];
            return true;
        } catch (const std::invalid_argument&) { return false; }
    }
    Vector2 position_of(int64_t id) const {
        if (!motors.count(id)) return {};
        auto p = world.body(id).pos;
        return Vector2(p.x,p.z);
    }
    void control(int64_t id, double left, double right) {
        if (motors.count(id)) motors.at(id)->command(left,right);
    }
    void advance(bool halted) {
        world.drive(motors, halted ? std::set<bot::Id>{1} : std::set<bot::Id>{});
    }
    Dictionary cast(Vector2 origin, Vector2 delta, double radius, int64_t exclude) const {
        Dictionary result;
        auto hit = world.cast({origin.x,origin.y},{delta.x,delta.y},radius,exclude);
        if (hit.id) {
            result["id"] = hit.id;
            result["time"] = hit.time;
            result["normal"] = Vector2(hit.normal.x,hit.normal.z);
            result["point"] = Vector2(hit.point.x,hit.point.z);
        }
        return result;
    }
    PackedInt64Array nearby(Vector2 point, double radius, int64_t exclude) const {
        PackedInt64Array result;
        for (auto id : world.nearby({point.x,point.y},radius,exclude)) result.append(id);
        return result;
    }
    void set_instantaneous(bool value) { motion.instantaneous = value; }
    bool is_instantaneous() const { return motion.instantaneous; }
    int64_t get_tick() const { return motion.state().tick; }
    double get_x() const { return motion.state().x; }
    double get_y() const { return motion.state().y; }
    double get_z() const { return motion.state().z; }
    double get_yaw() const { return motion.state().yaw; }
    double get_left() const { return motion.state().left; }
    double get_right() const { return motion.state().right; }
    double get_radius() const { return bot::Motion::radius; }

protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("configure_push", "enabled"), &FlatMotion::configure_push);
        ClassDB::bind_method(D_METHOD("remove_wall", "id"), &FlatMotion::remove_wall);
        ClassDB::bind_method(D_METHOD("add_wall", "id", "area"), &FlatMotion::add_wall);
        ClassDB::bind_method(D_METHOD("add_robot", "id", "position", "mass"), &FlatMotion::add_robot);
        ClassDB::bind_method(D_METHOD("position_of", "id"), &FlatMotion::position_of);
        ClassDB::bind_method(D_METHOD("control", "id", "left", "right"), &FlatMotion::control);
        ClassDB::bind_method(D_METHOD("cast", "origin", "delta", "radius", "exclude"), &FlatMotion::cast);
        ClassDB::bind_method(D_METHOD("nearby", "point", "radius", "exclude"), &FlatMotion::nearby);
        ClassDB::bind_method(D_METHOD("command", "left_rpm", "right_rpm"), &FlatMotion::command);
        ClassDB::bind_method(D_METHOD("advance", "halted"), &FlatMotion::advance, DEFVAL(false));
        ClassDB::bind_method(D_METHOD("set_instantaneous", "value"), &FlatMotion::set_instantaneous);
        ClassDB::bind_method(D_METHOD("is_instantaneous"), &FlatMotion::is_instantaneous);
        ADD_PROPERTY(PropertyInfo(Variant::BOOL, "instantaneous"), "set_instantaneous", "is_instantaneous");
        ClassDB::bind_method(D_METHOD("get_tick"), &FlatMotion::get_tick);
        ADD_PROPERTY(PropertyInfo(Variant::INT, "tick"), "", "get_tick");
        auto expose = [](const char* name, const char* getter, double (FlatMotion::*method)() const) {
            ClassDB::bind_method(D_METHOD(getter), method);
            ADD_PROPERTY(PropertyInfo(Variant::FLOAT, name), "", getter);
        };
        expose("x", "get_x", &FlatMotion::get_x);
        expose("y", "get_y", &FlatMotion::get_y);
        expose("z", "get_z", &FlatMotion::get_z);
        expose("yaw", "get_yaw", &FlatMotion::get_yaw);
        expose("left", "get_left", &FlatMotion::get_left);
        expose("right", "get_right", &FlatMotion::get_right);
        expose("radius", "get_radius", &FlatMotion::get_radius);
    }
};

extern "C" GDExtensionBool GDE_EXPORT bot_physics_init(
    GDExtensionInterfaceGetProcAddress proc, GDExtensionClassLibraryPtr library,
    GDExtensionInitialization* initialization) {
    GDExtensionBinding::InitObject init(proc, library, initialization);
    init.register_initializer([](ModuleInitializationLevel level) {
        if (level == MODULE_INITIALIZATION_LEVEL_SCENE) {
            GDREGISTER_CLASS(FlatMotion);
            GDREGISTER_CLASS(RobotVM);
            register_terrain_space();
            register_generator();
            register_death_journal();
        }
    });
    init.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
    return init.init();
}




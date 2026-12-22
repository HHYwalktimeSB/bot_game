#pragma once
#include "fleet.hpp"
#include "terrain.hpp"
#include <algorithm>
#include <cmath>

namespace bot {
struct Controls {
    Vec direction;
    double pack, climb;
    bool jump, sprint, crouch, terminal, vault, shove = false;
};
class Controller {
    static double length(Vec v) { return std::hypot(v.x,v.z); }
    double distance = 0;
public:
    Vec speed, inherited;
    double stamina = 100, load = 0, standing = 1.75;
    bool crouched = false, footstep = false;

    static bool configure(World& world, Id id, bool heavy) {
        if (!world.bodies.count(id)) return false;
        auto& b = world.bodies.at(id);
        const bool resized = heavy != b.deck;
        b.mass = heavy ? 500 : 30;
        b.capacity = heavy ? 250 : 0;
        b.vertical.top = heavy ? .65 : .45;
        b.deck = heavy;
        b.shape = {{{},.8}};
        if (heavy) {
            b.shape.push_back({{0,1},.8});
            b.shape.push_back({{0,-1},.8});
        }
        if (resized) world.index_bodies();
        return true;
    }

    // Stage the controller and walker before advancing any VM.
    bool advance(World& world,Terrain& terrain,Fleet& fleet,Walker& player,Controls in, Guests* guests=nullptr) {
        if (!std::isfinite(in.pack) || in.pack<0 || !std::isfinite(in.climb)) return false;
        Walker a = player;
        auto c = *this;
        const Vec origin = a.feet.p;
        const bool grounded = a.mode == Mode::Ground;
        const bool blocked = in.pack>60 || in.terminal;
        const double effort = 1+in.pack/100;
        if (in.terminal) in.crouch = crouched;
        if (in.crouch || !world.cast(origin,{},a.ability.radius-1e-6,0,
            {a.feet.y,a.feet.y+standing}).id) c.crouched = in.crouch;
        a.ability.height = c.crouched ? standing*.6 : standing;
        if (blocked) in.direction = {};
        const bool run = grounded && !c.crouched && in.sprint && stamina>=1 && length(in.direction)>0;
        const Vec desired = in.direction*((c.crouched?1.7:run?7.:4.)/effort);
        const Vec diff = desired-speed;
        c.speed = speed+diff*std::min(1.,(grounded?24.:4.)/60/std::max(1e-9,length(diff)));
        if (in.pack>60 && grounded) c.speed = {};
        bool action = false;
        if (!blocked && stamina>=12*effort) {
            if (in.jump) action = terrain.jump(a);
            else if (in.vault) action = terrain.vault(a,in.direction);
        }
        if (action) {
            c.stamina -= 12*effort;
            c.speed = c.speed+inherited;
        } else if (run) c.stamina = std::max(0.,stamina-.3*effort);
        else c.stamina = std::min(100.,stamina+.15);

        a.joint = true;
        if (!terrain.tick(a,c.speed,blocked?0:std::clamp(in.climb,-1.,1.))) return false;
        a.joint = false;
        // Keep a falling player above a moving creature until their footprints separate.
        if (guests) for (const auto& [id,g]:*guests) {
            const auto& b=g.body;
            if (length(origin-b.pos)>=a.ability.radius+b.shape.front().radius) continue;
            if (player.feet.y>=b.vertical.top && a.feet.y<b.vertical.top) {
                a.feet.y=b.vertical.top;
                a.velocity=0;
                a.support=0;
                a.mode=Mode::Air;
            } else if (player.feet.y+player.ability.height<=b.vertical.bottom &&
                       a.feet.y+a.ability.height>b.vertical.bottom) {
                a.ability.height=player.ability.height;
                c.crouched=crouched;
                a.feet.y=b.vertical.bottom-a.ability.height;
                a.velocity=0;
                a.support=0;
                a.mode=Mode::Air;
            }
        }
        Passenger p{};
        p.body.pos = origin;
        p.body.mass = 75+in.pack;
        p.guests = guests;
        const bool shove = in.shove && grounded && !blocked && !action && stamina>=1 && length(in.direction)>0;
        p.body.capacity = blocked ? 0 : shove ? 100 : 40;
        p.body.shape = {{{},a.ability.radius}};
        p.body.vertical = {a.feet.y,a.feet.y+a.ability.height};
        p.motion.delta = a.feet.p-origin;
        if (world.bodies.count(a.support) && world.body(a.support).deck) p.platform = a.support;
        const bool old_push = world.pushing;
        world.pushing = true;
        fleet.advance(&p);
        world.pushing = old_push;
        if (shove && p.body.did_push && length(p.body.pos-origin)>1e-7)
            c.stamina = std::max(0.,(run ? c.stamina : stamina)-.25*effort);
        a.feet.p = p.body.pos;
        c.inherited = p.carry*60;
        c.load = p.platform ? p.body.mass : 0;
        const Vec travel = a.feet.p-origin-p.carry;
        if (a.mode==Mode::Ground) c.distance += length(travel);
        c.footstep = c.distance>=1.6;
        if (c.footstep) c.distance -= 1.6;
        player = a;
        *this = c;
        return true;
    }
};
}

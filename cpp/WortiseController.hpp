#pragma once
// Generate the standalone include with tools/export_cpp.py. Uses the same policy
// as W.controller, the Lua runtime already shipped by JasperEngine and its bridge.
#include "native/NativeBridge.h"
#include "script/LuaJson.h"
#include "lua.hpp"
#include <atomic>
#include <initializer_list>
#include <memory>
#include <stdexcept>
#include <string>
#include <utility>

namespace wortise {

class Controller final {
public:
    using Json = jasperengine::NativeJson;
    using Bridge = jasperengine::NativeBridge;

    explicit Controller(const Json& config, jasperengine::AsyncOwner owner = {}) : owner_(owner) {
        if (!L()) throw std::bad_alloc();
        open("_G", luaopen_base);
        open(LUA_TABLIBNAME, luaopen_table);
        open(LUA_MATHLIBNAME, luaopen_math);
        open(LUA_STRLIBNAME, luaopen_string);
        // No game scripts, file access or dynamically supplied policy code.
        for (auto k : {"dofile", "loadfile", "load"}) {
            lua_pushnil(L());
            lua_setglobal(L(), k);
        }
        static constexpr char policy[] =
#include "WortisePolicy.inc"
        ;
        check(luaL_loadbufferx(L(), policy, sizeof(policy)-1, "@wortise_controller.lua", "t"));
        check(lua_pcall(L(), 0, 1, 0));
        push(config);
        static std::atomic<unsigned long> serial{0};
        push("w.cpp." + std::to_string(++serial) + ".");
        check(lua_pcall(L(), 2, 1, 0));
        // Stack index 1 holds the private controller for its entire lifetime.
        listener_ = Bridge::on("Wortise", "event", [weak=weakInbox()](const Json& event) {
            if (auto q = weak.lock()) q->push_back(Json{{"event",event}});
        }, owner_);
    }

    Controller(const Controller&) = delete;
    Controller& operator=(const Controller&) = delete;
    ~Controller() {
        if (listener_) {
            try { stop(); } catch (...) {} // never propagate through an engine destructor
            if (listener_) Bridge::off(listener_);
        }
    }

    void tick(const Json& frame) {
        if (!listener_) return;
        Json messages = std::exchange(*inbox_, Json::array());
        call("tick", {frame, std::move(messages)});
        flush();
    }
    bool ready(const std::string& name) { return call("ready", {name}).get<bool>(); }
    Json status() { return call("status"); }
    Json status(const std::string& name) { return call("status", {name}); }
    Json poll() { return call("poll"); } // null when drained
    void enable(const std::string& name, bool enabled) { call("enable", {name,enabled}); flush(); }
    void visible(const std::string& name, bool visible) { call("visible", {name,visible}); flush(); }
    bool place(const std::string& name, const Json& rect) {
        bool sent = call("place", {name,rect}).get<bool>();
        flush();
        return sent;
    }
    bool show(const std::string& name, const std::string& attemptId = {}) {
        bool sent = (attemptId.empty() ? call("show", {name}) : call("show", {name,attemptId})).get<bool>();
        flush();
        return sent;
    }
    bool privacy() {
        bool sent = call("privacy").get<bool>();
        flush();
        return sent;
    }
    bool stop() {
        if (!listener_) return true;
        if (!call("stop").get<bool>()) return false;
        flush();
        Bridge::off(std::exchange(listener_, 0));
        inbox_.reset();
        return true;
    }

private:
    std::unique_ptr<lua_State, decltype(&lua_close)> state_{luaL_newstate(), lua_close};
    jasperengine::AsyncOwner owner_;
    std::shared_ptr<Json> inbox_ = std::make_shared<Json>(Json::array());
    uint64_t listener_ = 0;
    std::weak_ptr<Json> weakInbox() const { return inbox_; }
    lua_State* L() const { return state_.get(); }

    void open(const char* name, lua_CFunction fn) {
        luaL_requiref(L(), name, fn, 1);
        lua_pop(L(), 1);
    }
    void push(const Json& value) {
        jasperengine::LuaJson::DecodeOptions options;
        options.nullAsNil = true;
        jasperengine::LuaJson::push(L(), value, options);
    }
    void check(int code) {
        if (code != LUA_OK) {
            const char* msg = lua_tostring(L(), -1);
            std::string error = msg ? msg : "Wortise controller error";
            lua_pop(L(), 1);
            throw std::runtime_error(error);
        }
    }
    Json call(const char* method, std::initializer_list<Json> args = {}) {
        lua_getfield(L(), 1, method);
        lua_pushvalue(L(), 1);
        for (const auto& value : args) push(value);
        check(lua_pcall(L(), static_cast<int>(args.size())+1, 1, 0));
        Json result;
        std::string error;
        jasperengine::LuaJson::EncodeOptions options;
        options.emptyAsObject = true;
        const bool ok = lua_isnil(L(), -1) || jasperengine::LuaJson::toJson(L(), -1, result, options, error);
        lua_pop(L(), 1);
        if (!ok) throw std::runtime_error(error);
        return result;
    }
    void flush() {
        for (const auto& cmd : call("drain")) {
            const auto id = cmd.at("id").get<uint64_t>();
            const auto& request = cmd.at("request");
            Bridge::callAsync("Wortise", "invoke", Json::array({request}),
                [weak=weakInbox(),id](const Json& value, const jasperengine::NativeError* error) {
                    if (auto q = weak.lock()) {
                        Json reply{{"id",id}};
                        if (error) reply["code"] = error->code;
                        else reply["value"] = value;
                        q->push_back(std::move(reply));
                    }
                }, false, owner_, cmd.at("timeout").get<double>());
        }
    }
};

} // namespace wortise

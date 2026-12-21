#include "WortiseController.hpp"
#include "thread/MainThreadQueue.h"
#include <cassert>
#include <iostream>

using namespace jasperengine;
using Json = NativeJson;

int main() {
    MainThreadQueue::setMainThread();
    int consent = 0, tracking = 0, loads = 0, destroyed = 0, grants = 0;
    std::string first, second;
    auto emit = [](Json e) { NativeBridge::emit("Wortise", "event", std::move(e)); };
    NativeBridge::registerPlugin("Wortise").asyncMethod("invoke", [&](NativeCall call) {
        const auto& q = call.args().at(0);
        const std::string op = q.at("op");
        if (op == "initialize") {
            assert(q.at("test") == true);
            call.resolve(Json{{"ready",true},{"platform","ios"}});
        } else if (op == "requestConsent" || op == "getConsent") {
            if (op == "requestConsent") ++consent;
            if (consent == 1 && op == "requestConsent") {
                call.reject("sdk_error", "Offline");
                return;
            }
            call.resolve(Json{{"finished",true},{"canRequestAds",consent > 1},
                {"canRequestPersonalizedAds",true},{"tracking",tracking ? "denied" : "notDetermined"}});
        } else if (op == "requestTracking") {
            assert(!loads && consent == 2);
            ++tracking;
            call.resolve(Json{{"status","denied"}});
        } else if (op == "load") {
            assert(tracking == 1);
            ++loads;
            auto id = q.at("slot");
            if (q.at("format") == "rewarded") (first.empty() ? first : second) = id.get<std::string>();
            if (q.at("format") == "native") assert(q.at("htmlId") == id);
            emit(Json{{"type","loaded"},{"slot",id},{"format",q.at("format")}});
            call.resolve(Json{{"loaded",true}});
        } else if (op == "place") {
            assert(q.at("htmlId") == q.at("slot"));
            const bool show = q.at("visible").get<bool>();
            if (show) assert(q.at("screenWidthPx") == 1326);
            emit(Json{{"type",show ? "shown" : "hidden"},{"slot",q.at("slot")}});
            call.resolve(Json{{"showing",show},{"placement",show ? "visible" : "hidden"}});
        } else if (op == "show") {
            assert(q.at("slot") == first);
            emit(Json{{"type","shown"},{"slot",first}});
            emit(Json{{"type","dismissed"},{"slot",first}});
            call.resolve(true);
        } else if (op == "destroy") {
            ++destroyed;
            call.resolve(true);
        } else {
            assert(false && "unexpected command");
        }
    });
    Json config{
        {"init",{{"appKey","editor"},{"test",true}}},
        {"placements",{
            {"coins",{{"format","rewarded"}}},
            {"launch",{{"format","appOpen"},{"localAsset","local-promo"}}},
            {"pause",{{"format","interstitial"},{"enabled",false}}},
            {"card",{{"format","native"},{"manualLayout",true},{"enabled",false}}}
        }}
    };
    wortise::Controller ads(config);
    auto advance = [&](int time) {
        for (int i=0; i<10; ++i) {
            MainThreadQueue::drain();
            ads.tick({{"nowMs",time},{"foreground",true},{"focused",true},{"canPrompt",true},{"canShow",true}});
            for (auto e = ads.poll(); !e.is_null(); e = ads.poll()) {
                if (e.at("type") == "rewarded") {
                    assert(e.at("attemptId") == "txn1" && e.at("slot") == first && e.at("name") == "coins");
                    ++grants;
                }
            }
        }
    };
    advance(0);
    assert(!loads && ads.status("launch").at("localAsset") == "local-promo");
    advance(29999);
    assert(!loads && !tracking);
    advance(30000);
    assert(loads == 2 && tracking == 1 && ads.status().at("phase") == "ready");
    assert(ads.ready("coins") && !ads.show("coins") && ads.show("coins","txn1"));
    assert(!ads.show("coins","txn2") && !ads.stop());
    advance(30001);
    assert(grants == 0 && !second.empty() && second != first && ads.ready("coins"));
    assert(!ads.show("coins","txn1") && !ads.stop());
    Json reward{{"type","rewarded"},{"slot",first},{"reward",{{"success",true}}}};
    emit(reward);
    emit(reward);
    advance(45000);
    assert(grants == 1 && destroyed == 1);
    ads.enable("pause", true);
    ads.enable("card", true);
    advance(45001);
    assert(ads.ready("pause"));
    Json rect{{"xPx",100},{"yPx",40},{"widthPx",620},{"heightPx",410},
              {"screenWidthPx",1326},{"screenHeightPx",612}};
    assert(ads.place("card",rect));
    advance(45002);
    assert(ads.status("card").at("showing") == true);
    rect["yPx"] = 400;
    assert(!ads.place("card",rect));
    advance(45003);
    assert(ads.status("card").at("showing") == false);
    assert(ads.stop() && ads.stop());
    MainThreadQueue::drain();
    MainThreadQueue::drain();
    assert(destroyed == 5 && NativeBridge::getStats().handlers == 0);
    NativeBridge::unregisterPlugin("Wortise");
    NativeBridge::shutdown();
    std::cout << "PASS JasperEngine C++ NativeBridge, UMP recovery, ATT, preload, delayed reward and release\n";
}

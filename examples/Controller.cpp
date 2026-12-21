// Generated include from tools/export_cpp.py. Keep one instance across scenes.
// No permission strings, paywall policy, placement IDs or grants are built in.
#include "WortiseController.hpp"
#include <chrono>
#include <functional>
#include <string>

class GameAds {
    using Json = wortise::Controller::Json;
    wortise::Controller ads;
public:
    explicit GameAds(const Json& init, const Json& units) : ads(Json{
        {"init",init}, {"att",true},
        {"placements",{
            {"coins",{{"format","rewarded"},{"adUnitId",units.at("coins")}}},
            {"level",{{"format","interstitial"},{"adUnitId",units.at("level")},{"enabled",false}}},
            {"launch",{{"format","appOpen"},{"adUnitId",units.at("launch")},{"enabled",false}}},
            {"card",{{"format","native"},{"adUnitId",units.at("card")},{"enabled",false},
                     {"manualLayout",true},{"localAsset","local-promo"}}}
        }}
    }) {}

    // Supply focused, foreground, canShow, canPrompt and resumed from the game.
    void update(Json frame, bool automaticAllowed, bool useCard,
                const std::function<void(const std::string&)>& grantOnce,
                const std::function<void(const Json&)>& onEvent) {
        using namespace std::chrono;
        frame["nowMs"] = duration_cast<milliseconds>(steady_clock::now().time_since_epoch()).count();
        ads.enable("level", automaticAllowed);
        ads.enable("launch", automaticAllowed);
        ads.enable("card", automaticAllowed && useCard);
        ads.tick(frame);
        for (auto e = ads.poll(); !e.is_null(); e = ads.poll()) {
            if (e.at("type") == "rewarded" && e.at("name") == "coins")
                grantOnce(e.at("attemptId").get<std::string>());
            onEvent(e);
        }
    }

    bool watch(const std::string& transaction) { return ads.show("coins", transaction); }
    bool levelEnded() { return ads.show("level"); }
    bool resumeOpportunity() { return ads.show("launch"); }
    bool privacySettings() { return ads.privacy(); }
    Json privacy() { return ads.status(); }
    Json card() { return ads.status("card"); }
    bool placeCard(const Json& visiblePixelRect) { return ads.place("card",visiblePixelRect); }
    void hideCard() { ads.visible("card", false); }
};

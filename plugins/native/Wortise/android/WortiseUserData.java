package io.jasper.wortise;

import android.content.Context;
import com.wortise.ads.AdSettings;
import com.wortise.ads.data.DataManager;
import com.wortise.ads.user.UserGender;
import java.util.ArrayList;
import java.util.List;
import org.json.JSONArray;
import org.json.JSONObject;
import static io.jasper.wortise.Wortise.*;

/** Optional Android-only parity with WortiseDataManager. Never include these values in events. */
final class WortiseUserData {
    private WortiseUserData() {}

    static Object apply(Context c, String op, JSONObject q) {
        switch (op) {
            case "clearUserData":
                DataManager.setAge(c, null);
                DataManager.setGender(c, null);
                DataManager.setEmails(c, null);
                AdSettings.setUserId(c, null);
                return true;
            case "getUserData":
                UserGender gender = DataManager.getGender(c);
                return map("age", DataManager.getAge(c), "gender", gender == null ? null : gender.name(),
                        "emails", DataManager.getEmails(c), "userId", AdSettings.getUserId(c));
            case "addEmail":
                DataManager.addEmail(c, string(q, "email", null));
                return true;
            case "setUserData":
                // Check the whole patch before passing any field to the SDK.
                int age = number(q, "age", -1, 0, 150);
                String genderName = string(q, "gender", "");
                require(genderName.isEmpty() || genderName.equals("FEMALE") || genderName.equals("MALE"),
                        "bad_args", "Invalid gender");
                String userId = string(q, "userId", "");
                List<String> emails = new ArrayList<>();
                if (q.has("emails")) {
                    JSONArray values = q.optJSONArray("emails");
                    require(values != null, "bad_args", "Expected an email array");
                    for (int i = 0; i < values.length(); i++) {
                        Object value = values.opt(i);
                        require(value instanceof String && !((String)value).trim().isEmpty(),
                                "bad_args", "Invalid email array");
                        emails.add((String)value);
                    }
                }
                if (age >= 0) DataManager.setAge(c, age);
                if (!genderName.isEmpty()) DataManager.setGender(c, UserGender.valueOf(genderName));
                if (!userId.isEmpty()) AdSettings.setUserId(c, userId);
                if (q.has("emails")) DataManager.setEmails(c, emails);
                return true;
            default: throw new Failure("unsupported", "Unknown operation");
        }
    }
}

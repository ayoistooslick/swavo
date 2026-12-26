using System.Diagnostics;
using System.Net.Http;
using System.Text.Json;

namespace Swavo.App;

/// <summary>
/// Legitimate Google paths only: a normal browser sign-in with the account name pre-filled, and
/// Google's OAuth 2.0 device flow when the user supplies their own OAuth client id through
/// SWAVO_GOOGLE_CLIENT_ID. SWAVO never reads passwords, cookies or tokens off the phone.
/// </summary>
public static class GoogleSignIn
{
    public static void Open(string url)
    {
        try { Process.Start(new ProcessStartInfo(url) { UseShellExecute = true }); }
        catch { }
    }

    public static string SignInUrl(string email) =>
        "https://accounts.google.com/ServiceLogin?Email=" + Uri.EscapeDataString(email) +
        "&continue=" + Uri.EscapeDataString("https://myaccount.google.com/");

    public static string DriveUrl => "https://drive.google.com/";
    public static string PhotosUrl => "https://photos.google.com/";
    public static string ChromeSyncUrl => "https://support.google.com/chrome/answer/185277";

    /// <summary>
    /// Runs Google's device authorisation flow: shows a user code, opens the verification page, polls
    /// for the token. Only works when the user registered their own OAuth client (installed app / TV).
    /// </summary>
    public static async Task<string> DeviceFlowAsync(string clientId, Action<string> onCode)
    {
        if (string.IsNullOrWhiteSpace(clientId))
            return "no google oauth client id. set SWAVO_GOOGLE_CLIENT_ID to your own desktop client id to use the device flow, or just use the browser sign-in.";
        try
        {
            using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(30) };
            var codeRes = await http.PostAsync("https://oauth2.googleapis.com/device/code", new FormUrlEncodedContent(new Dictionary<string, string>
            {
                ["client_id"] = clientId,
                ["scope"] = "openid email https://www.googleapis.com/auth/drive.file",
            }));
            using var codeDoc = JsonDocument.Parse(await codeRes.Content.ReadAsStringAsync());
            var cj = codeDoc.RootElement;
            if (!cj.TryGetProperty("user_code", out var userCode))
                return "google said no: " + (cj.TryGetProperty("error_description", out var ed) ? ed.GetString() : cj.ToString());
            var deviceCode = cj.GetProperty("device_code").GetString() ?? "";
            var verify = cj.TryGetProperty("verification_url", out var vu) ? vu.GetString() ?? "https://www.google.com/device" : "https://www.google.com/device";
            var interval = cj.TryGetProperty("interval", out var iv) ? iv.GetInt32() : 5;
            var lifetime = cj.TryGetProperty("expires_in", out var ex) ? ex.GetInt32() : 900;
            onCode($"go to {verify} and type {userCode.GetString()}");
            Open(verify);
            var deadline = DateTime.UtcNow.AddSeconds(lifetime);
            while (DateTime.UtcNow < deadline)
            {
                await Task.Delay(interval * 1000);
                var tokRes = await http.PostAsync("https://oauth2.googleapis.com/token", new FormUrlEncodedContent(new Dictionary<string, string>
                {
                    ["client_id"] = clientId,
                    ["device_code"] = deviceCode,
                    ["grant_type"] = "urn:ietf:params:oauth:grant-type:device_code",
                }));
                using var tokDoc = JsonDocument.Parse(await tokRes.Content.ReadAsStringAsync());
                var tj = tokDoc.RootElement;
                if (tj.TryGetProperty("access_token", out _))
                    return "signed in. google approved the device. the token stays in memory and is never sent to your phone.";
                var err = tj.TryGetProperty("error", out var e1) ? e1.GetString() ?? "" : "";
                if (err == "authorization_pending") continue;
                if (err == "slow_down") { interval += 5; continue; }
                return "google said: " + err;
            }
            return "that code timed out. try again.";
        }
        catch (Exception ex)
        {
            return "google sign-in didn't finish: " + ex.Message;
        }
    }
}

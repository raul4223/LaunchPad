import Foundation

// An existing pin remembers whether the application supplied a Dock plug-in
// when it was first pinned. Refresh only that flag, retaining its GUID/order.
let domain = "com.apple.dock" as CFString
CFPreferencesAppSynchronize(domain)
if var tiles = CFPreferencesCopyAppValue("persistent-apps" as CFString, domain) as? [[String: Any]] {
    var changed = false
    for index in tiles.indices {
        guard var data = tiles[index]["tile-data"] as? [String: Any],
              data["bundle-identifier"] as? String == "dev.raul.launchpad" else { continue }
        if data["dock-extra"] as? Bool != true {
            data["dock-extra"] = true
            tiles[index]["tile-data"] = data
            changed = true
        }
    }
    if changed {
        CFPreferencesSetAppValue("persistent-apps" as CFString, tiles as CFArray, domain)
        CFPreferencesAppSynchronize(domain)
        print("LaunchPad: metadado da extensão do Dock atualizado; ordem e demais ícones preservados.")
    }
}

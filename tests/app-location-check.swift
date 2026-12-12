import Foundation

// Yapper offers to move into Applications whenever it runs from anywhere it can't update itself.
@main struct AppLocationCheck {
    static func main() {
        let home = "/Users/ada"
        assert(AppLocation.place(of: "/Applications/Yapper.app", home: home) == .applications)
        assert(AppLocation.place(of: "/Users/ada/Applications/Yapper.app", home: home) == .applications)
        assert(AppLocation.place(of: "/private/var/folders/x/T/AppTranslocation/1234/d/Yapper.app", home: home) == .translocated)
        assert(AppLocation.place(of: "/Volumes/Yapper/Yapper.app", home: home) == .diskImage)
        assert(AppLocation.place(of: "/Users/ada/Downloads/Yapper.app", home: home) == .elsewhere)
        assert(AppLocation.place(of: "/Applications2/Yapper.app", home: home) == .elsewhere)
        assert(!AppLocation.shouldOffer(.applications, declined: false))
        assert(AppLocation.shouldOffer(.translocated, declined: false))
        assert(AppLocation.shouldOffer(.elsewhere, declined: false))
        assert(!AppLocation.shouldOffer(.diskImage, declined: true))
        print("PASS app location: Applications, translocated, disk image, elsewhere, declined")
    }
}

# scripts/update-cask.sh sets the version and sha256 after each release.
cask "quick-transform" do
  version "1.1.0"
  sha256 "6751d712966a62cd30722cb552225a5f79b3703cfdd2cef6a80a7a671f676d28"

  url "https://github.com/dfernandez79/quick-transform/releases/download/v#{version}/Quick-Transform-#{version}.zip"
  name "Quick Transform"
  desc "Menu bar app that runs commands on the selected text"
  homepage "https://github.com/dfernandez79/quick-transform"

  depends_on arch: :arm64
  depends_on macos: :tahoe

  app "Quick Transform.app"

  uninstall quit: "com.diegoux.quicktransform"

  zap trash: [
    "~/Library/Application Support/QuickTransform",
    "~/Library/Preferences/com.diegoux.quicktransform.plist",
  ]
end

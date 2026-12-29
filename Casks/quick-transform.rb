# scripts/update-cask.sh sets the version and sha256 after each release.
cask "quick-transform" do
  version "0.0.0"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"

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

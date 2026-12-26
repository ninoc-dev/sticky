#!/bin/zsh
# Uploads build/Sticky.dmg to Apple for checking and attaches the answer, so other Macs open it without a warning.
# NOTARY_PROFILE is the name of a login saved with `xcrun notarytool store-credentials`.
cd "${0:A:h}"
P=${NOTARY_PROFILE:?set it to the name of your saved notarytool login}
R=$(xcrun notarytool submit build/Sticky.dmg --keychain-profile $P --wait --output-format json) 
echo $R
if [[ $(echo $R | plutil -extract status raw - 2>/dev/null) != Accepted ]]; then
  id=$(echo $R | plutil -extract id raw - 2>/dev/null) && xcrun notarytool log $id --keychain-profile $P
  exit 1
fi
xcrun stapler staple build/Sticky.dmg && xcrun stapler validate build/Sticky.dmg &&
  spctl -a -t open --context context:primary-signature -vv build/Sticky.dmg

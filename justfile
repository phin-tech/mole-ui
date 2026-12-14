set shell := ["bash", "-euo", "pipefail", "-c"]

import 'release.just'

default:
    @just --list

# Parser and protocol tests (never touches the real mo)
test:
    swift test

# Regenerate MoleUI.xcodeproj from project.yml
gen:
    xcodegen generate

# Build the app into build/
build: gen
    xcodebuild -project MoleUI.xcodeproj -scheme MoleUI -configuration Release -derivedDataPath build -quiet build

# Build and launch
run: build
    open "build/Build/Products/Release/Mole UI.app"

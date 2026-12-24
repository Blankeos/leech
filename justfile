# Blood installs itself in ~/.blood/bin, which is not always on the PATH.
export PATH := env('PATH') + ":" + home_directory() + "/.blood/bin"

default:
    just --list

[doc('Run the app from source')]
run:
    blood run

[doc('Build build/leech')]
build:
    blood build --release -o build/leech

test:
    blood test

[doc('Types only')]
check:
    blood check

[doc('Render the stills into docs/shots, without opening a window')]
shots: build
    mkdir -p docs/shots
    ./build/leech --shots docs/shots

[doc('Build dist/Leech.app')]
bundle:
    scripts/bundle.sh

[doc('Render the promo film to dist/leech-promo.mp4')]
promo:
    scripts/promo.sh

[doc('Redraw the app icon')]
icon:
    scripts/icon.sh

[doc('Bump the version, tag it and release (patch, minor or major)')]
tag bump="":
    scripts/tag_and_release.sh {{ bump }}

[doc('Publish the current tag from this Mac, when GitHub has no Mac runner free')]
publish:
    scripts/publish.sh

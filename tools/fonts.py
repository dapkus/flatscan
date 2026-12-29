"""Where to find a plain sans font for made-up test pages and for setting words to measure them against.

The first that exists of $FLATSCAN_FONT and the paths below. On Linux CI that is Liberation Sans, as before;
on a Mac without those fonts, Arial."""
import os

CANDIDATES = (
    "/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf",  # fonts-liberation (CI)
    "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",                  # fonts-dejavu-core (CI)
    "/System/Library/Fonts/Supplemental/Arial.ttf",                     # macOS
)


def sans():
    """Path of the font to use; FileNotFoundError naming every place looked if there is none."""
    tried = ([os.environ["FLATSCAN_FONT"]] if os.environ.get("FLATSCAN_FONT") else []) + list(CANDIDATES)
    for path in tried:
        if os.path.isfile(path):
            return path
    raise FileNotFoundError("no sans font: looked for " + ", ".join(tried)
                            + "; install fonts-liberation, or set FLATSCAN_FONT to a .ttf")

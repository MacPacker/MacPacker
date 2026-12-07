# lrzip in the App Store

Con Kolivas, lrzip's author and maintainer, allowed MacPacker to include lrzip
and to distribute it through Apple's App Store:

- **Asked** in https://github.com/ckolivas/lrzip/issues/281, "License
  question", opened by sarensw (MacPacker's author) on 2026-12-07 at 01:16 UTC.
- **Answered** by ckolivas on 2026-12-07 at 21:34:27 UTC,
  https://github.com/ckolivas/lrzip/issues/281#issuecomment-7496839213: "Yes
  that's fine, thanks." He closed the issue a second later (event 38542093868).

The question, as asked:

> I'm the dev of the open source archive manager MacPacker for macOS and wanted
> to ask whether I can include lrzip in it. As my app is GPL as well they are
> compatible. But besides of direct download via the website, brew, GitHub
> Releases, I also allow my users to download MacPacker via the Apple App
> Store. And there are some compatibility issues with GPL and App Store. This is
> the reason why I wanted to ask officially whether I am allowed to include
> lrzip, in order to allow MacPacker users to read and write this type of
> archive format/compression, and distribute it via the App Store.

This is a permission on top of the GPL, for the copyright Con Kolivas holds in
lrzip. Everything else of the GPL still applies: lrzip's source, and this
folder's, stay published. It covers both lrzip programs MacPacker carries
(`../CLrzip06` builds lrzip 0.660 from the same repository).

Not covered, as they hold their own copyright: rzip, which lrzip grew from, by
Andrew Tridgell and Rusty Russell, and lrzip's other contributors, Peter Hyman
and Serge Belyshev among them. LZO (`../CLzo`) is Markus Oberhumer's, asked
separately.

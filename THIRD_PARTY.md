# Third-party work in FlatScan

## UVDoc

The app carries the UVDoc model as `App/FlatScanCapture/Models/UVDoc_fp16.mlpackage`,
converted to Core ML from the authors' published weights. It is used by the
experimental "Iron out wrinkles" switch.

- Work: *UVDoc: Neural Grid-based Document Unwarping*, Floor Verhoeven, Tanguy
  Magne, Olga Sorkine-Hornung, 2023. <https://github.com/tanguymagne/UVDoc>
- Licence: MIT, for the code and the weights. The full text is in
  `App/FlatScanCapture/Models/LICENSE-UVDoc.txt` and ships inside the app.
- Open point: the terms of the data the model was trained on have not been
  checked. Check them before any public release.

MIT License

Copyright (c) 2023 Tanguy MAGNE

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

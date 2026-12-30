# Third-Party Licenses

TailRemote is licensed under the **GNU Affero General Public License v3.0 (AGPL-3.0)** (see [LICENSE](LICENSE)).

Components used by Kiwy Remote and its upstream project include the following libraries.

| Component | Platform | License | Source |
|---|---|---|---|
| **WebRTC** | macOS viewer and media tests | BSD-3-Clause | https://github.com/stasel/WebRTC |
| **Mbed TLS** | macOS, Windows | Apache-2.0 OR GPL-2.0-or-later | https://github.com/Mbed-TLS/mbedtls |
| **ZXing.Net** · Michael Jahn | Windows, local QR decoding | Apache-2.0 | https://github.com/micjahn/ZXing.Net |
| **Java-WebSocket 1.6.1** | Android | MIT | https://github.com/TooTallNate/Java-WebSocket |
| **SLF4J API and NOP 2.0.20** | Android | MIT | https://www.slf4j.org/license.html |
| **ZXing Core** | Android, QR scanning and display | Apache-2.0 | https://github.com/zxing/zxing |
| **QRCoder** | Windows, QR display | MIT | https://github.com/codebude/QRCoder |

### Optional Runtime Downloads (Not Bundled)

- **Virtual Display Driver** (Windows, MIT, https://github.com/VirtualDrivers/Virtual-Display-Driver): optionally downloaded and installed on demand when the user enables virtual displays.

### Test & Benchmark Dependencies (Not Bundled in Releases)

- **`RTCAudioDeviceSupport`** (macOS, BSD-3-Clause) supports the reference receiver in `MediaTransportTests` (see [macos/Sources/RTCAudioDeviceSupport/LICENSE](macos/Sources/RTCAudioDeviceSupport/LICENSE)).

---

### Opus / RFC 6716 BSD-3-Clause License Notice

`shared/TailOpus.c` incorporates CELT reference tables and range-coding / bit-allocation algorithms derived from Opus / RFC 6716:

```text
Copyright 2001-2011 Xiph.Org, Skype Limited, Octasic,
                    Jean-Marc Valin, Timothy B. Terriberry,
                    CSIRO, Gregory Maxwell, Mark Borgerding,
                    Erik de Castro Lopo

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions
are met:

- Redistributions of source code must retain the above copyright
notice, this list of conditions and the following disclaimer.

- Redistributions in binary form must reproduce the above copyright
notice, this list of conditions and the following disclaimer in the
documentation and/or other materials provided with the distribution.

- Neither the name of Internet Society, IETF or IETF Trust, nor the
names of specific contributors, may be used to endorse or promote
products derived from this software without specific prior written
permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
``AS IS'' AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER
OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF
LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING
NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```

## Kiwy Remote additions

- Android uses [ZXing Core](https://github.com/zxing/zxing) under [Apache 2.0](android/ZXing-LICENSE.txt) and [WebRTC SDK for Android](https://github.com/webrtc-sdk/android).
- The macOS viewer uses [WebRTC](https://github.com/stasel/WebRTC). Its build includes the framework's license.
- The Windows desktop application uses [QRCoder](https://github.com/codebude/QRCoder) under MIT and [Microsoft Edge WebView2](https://www.nuget.org/packages/Microsoft.Web.WebView2/) under its SDK terms. The runtime is installed separately.

### QRCoder 1.7.0

Copyright © 2013-2025 Raffael Herrmann. Copyright © 2024-2025 Shane Krueger. All rights reserved.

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

### Kiwy native Windows session client

The macOS and Android clients use [IronRDP](https://github.com/Devolutions/IronRDP) under MIT or Apache-2.0, rustls, and their dependencies. The exact versions appear in native/rdp/Cargo.lock. The client builds include the collected Native-Licenses.txt file in Resources or assets.

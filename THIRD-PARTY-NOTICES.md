# Third-Party Notices

ThreeMojo incorporates or derives from the third-party software listed below.
These notices are reproduced as required by the respective licenses, and
nothing in ThreeMojo's own [LICENSE](LICENSE) limits any rights you hold in
this upstream software directly.

---

## three.js

<https://github.com/mrdoob/three.js>

ThreeMojo's `math/` and `render/` modules are a port of three.js to Mojo. The
class names, method semantics, and overall structure follow three.js; the Mojo
implementation is original work. three.js is distributed under the MIT License,
reproduced in full below.

Anyone may obtain three.js directly from its authors under the MIT License. The
noncommercial restriction in ThreeMojo's own license applies only to
ThreeMojo's code and has no effect whatsoever on your rights in three.js.

```
The MIT License

Copyright © 2010-2026 three.js authors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
THE SOFTWARE.
```

---

## OpenEXR and TinyEXR

The PXR24, B44/B44A and DWA decoders in `render/exr.mojo` also derive from
[OpenEXR 3.1.5](https://github.com/AcademySoftwareFoundation/openexr/tree/v3.1.5).
The DWA inverse DCT and transfer functions preserve the reference arithmetic.
The additional upstream copyright and BSD-3-Clause notice follow.

```
Copyright (c) DreamWorks Animation LLC and Contributors of the OpenEXR Project.
Copyright (c) Contributors to the OpenEXR Project. All rights reserved.

Redistribution and use in source and binary forms, with or without modification, are permitted provided that the following conditions are met:

1. Redistributions of source code must retain the above copyright notice, this list of conditions and the following disclaimer.

2. Redistributions in binary form must reproduce the above copyright notice, this list of conditions and the following disclaimer in the documentation and/or other materials provided with the distribution.

3. Neither the name of the copyright holder nor the names of its contributors may be used to endorse or promote products derived from this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```


`render/exr.mojo` ports three.js's `EXRLoader`, whose PIZ decoder -- the
Huffman coder, the wavelet and the lookup table -- derives from the original
Industrial Light & Magic OpenEXR implementation and from TinyEXR. Their
notices, as three.js preserves them:

```
Copyright (c) 2014 - 2017, Syoyo Fujita
All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are met:
    * Redistributions of source code must retain the above copyright
      notice, this list of conditions and the following disclaimer.
    * Redistributions in binary form must reproduce the above copyright
      notice, this list of conditions and the following disclaimer in the
      documentation and/or other materials provided with the distribution.
    * Neither the name of the Syoyo Fujita nor the
      names of its contributors may be used to endorse or promote products
      derived from this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND
ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
DISCLAIMED. IN NO EVENT SHALL <COPYRIGHT HOLDER> BE LIABLE FOR ANY
DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
(INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND
ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```

```
Copyright (c) 2002, Industrial Light & Magic, a division of Lucas
Digital Ltd. LLC

All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are
met:
*       Redistributions of source code must retain the above copyright
notice, this list of conditions and the following disclaimer.
*       Redistributions in binary form must reproduce the above
copyright notice, this list of conditions and the following disclaimer
in the documentation and/or other materials provided with the
distribution.
*       Neither the name of Industrial Light & Magic nor the names of
its contributors may be used to endorse or promote products derived
from this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
"AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```

---

## Arm ASTC Encoder

<https://github.com/ARM-software/astc-encoder/tree/30aabb3f42406df45a910d8496f9bee17eeba9bb>

The raw ASTC tests use Arm astcenc 5.3.0 as an independent reference.
`tools/references/astc_reference.cpp` calls its public API. The generated
hex fixtures under `assets/ktx2/raw_astc_*` store the reference texels.
No Arm binary or source file is bundled. The raw decode rounding in
`render/uastc_hdr.mojo` follows its UNORM8 and FP16 profiles.

Arm astcenc is licensed under Apache-2.0, reproduced in the Basis Universal
section below. The endpoint and interpolation source notices state:

```
Copyright 2011-2023 Arm Limited
Copyright 2011-2024 Arm Limited
Licensed under the Apache License, Version 2.0 (the "License");
you may not use this file except in compliance with the License.
You may obtain a copy of the License at
http://www.apache.org/licenses/LICENSE-2.0
```

---

## Basis Universal

<https://github.com/BinomialLLC/basis_universal>

`render/uastc.mojo` and `render/etc1s.mojo` port the UASTC LDR 4x4 unpacker
and the ETC1S slice, codebook and Huffman decoders of `basisu_transcoder.cpp`
and `basisu_transcoder_internal.h`, with their tables: the UASTC mode, range,
partition, anchor and weight tables, the ASTC endpoint unquantization
constants, and the ETC1 intensity tables. `render/uastc_hdr.mojo` ports the
ASTC block unpacker and decoder of `basisu_astc_helpers.h`, with its trit and
quint tables, block mode layouts and partition hash, and `render/etc1s.mojo`
ports the video frame prediction of `basisu_transcoder.cpp`. The port is a
translation to Mojo and changes the code: it decodes only to RGBA bytes or
floats, and it refuses malformed data with an error where the original returns
false or reads on. Basis
Universal is distributed under the Apache License 2.0, reproduced in full
below, with this notice:

```
Basis Universal Supercompressed GPU Texture Compression Library

Copyright (c) 2016-2026 Binomial LLC.
All rights reserved except as granted under the Apache 2.0 license.
"Basis Universal" is a trademark of Binomial LLC.

The documents in the Basis Universal wiki, and the Basis Universal library,
example, and tool source code, fall under the Apache 2.0 license, unless
otherwise explicitly indicated.
```

The test files under `assets/ktx2/` were written by the Basis Universal
encoder that the ktx2-encoder package bundles, except
`uastc_hdr_blocks.ktx2`, which holds random ASTC blocks. The raw ASTC
text fixtures use the separate Arm reference described above.

```
                                 Apache License
                           Version 2.0, January 2004
                        http://www.apache.org/licenses/

   TERMS AND CONDITIONS FOR USE, REPRODUCTION, AND DISTRIBUTION

   1. Definitions.

      "License" shall mean the terms and conditions for use, reproduction,
      and distribution as defined by Sections 1 through 9 of this document.

      "Licensor" shall mean the copyright owner or entity authorized by
      the copyright owner that is granting the License.

      "Legal Entity" shall mean the union of the acting entity and all
      other entities that control, are controlled by, or are under common
      control with that entity. For the purposes of this definition,
      "control" means (i) the power, direct or indirect, to cause the
      direction or management of such entity, whether by contract or
      otherwise, or (ii) ownership of fifty percent (50%) or more of the
      outstanding shares, or (iii) beneficial ownership of such entity.

      "You" (or "Your") shall mean an individual or Legal Entity
      exercising permissions granted by this License.

      "Source" form shall mean the preferred form for making modifications,
      including but not limited to software source code, documentation
      source, and configuration files.

      "Object" form shall mean any form resulting from mechanical
      transformation or translation of a Source form, including but
      not limited to compiled object code, generated documentation,
      and conversions to other media types.

      "Work" shall mean the work of authorship, whether in Source or
      Object form, made available under the License, as indicated by a
      copyright notice that is included in or attached to the work
      (an example is provided in the Appendix below).

      "Derivative Works" shall mean any work, whether in Source or Object
      form, that is based on (or derived from) the Work and for which the
      editorial revisions, annotations, elaborations, or other modifications
      represent, as a whole, an original work of authorship. For the purposes
      of this License, Derivative Works shall not include works that remain
      separable from, or merely link (or bind by name) to the interfaces of,
      the Work and Derivative Works thereof.

      "Contribution" shall mean any work of authorship, including
      the original version of the Work and any modifications or additions
      to that Work or Derivative Works thereof, that is intentionally
      submitted to Licensor for inclusion in the Work by the copyright owner
      or by an individual or Legal Entity authorized to submit on behalf of
      the copyright owner. For the purposes of this definition, "submitted"
      means any form of electronic, verbal, or written communication sent
      to the Licensor or its representatives, including but not limited to
      communication on electronic mailing lists, source code control systems,
      and issue tracking systems that are managed by, or on behalf of, the
      Licensor for the purpose of discussing and improving the Work, but
      excluding communication that is conspicuously marked or otherwise
      designated in writing by the copyright owner as "Not a Contribution."

      "Contributor" shall mean Licensor and any individual or Legal Entity
      on behalf of whom a Contribution has been received by Licensor and
      subsequently incorporated within the Work.

   2. Grant of Copyright License. Subject to the terms and conditions of
      this License, each Contributor hereby grants to You a perpetual,
      worldwide, non-exclusive, no-charge, royalty-free, irrevocable
      copyright license to reproduce, prepare Derivative Works of,
      publicly display, publicly perform, sublicense, and distribute the
      Work and such Derivative Works in Source or Object form.

   3. Grant of Patent License. Subject to the terms and conditions of
      this License, each Contributor hereby grants to You a perpetual,
      worldwide, non-exclusive, no-charge, royalty-free, irrevocable
      (except as stated in this section) patent license to make, have made,
      use, offer to sell, sell, import, and otherwise transfer the Work,
      where such license applies only to those patent claims licensable
      by such Contributor that are necessarily infringed by their
      Contribution(s) alone or by combination of their Contribution(s)
      with the Work to which such Contribution(s) was submitted. If You
      institute patent litigation against any entity (including a
      cross-claim or counterclaim in a lawsuit) alleging that the Work
      or a Contribution incorporated within the Work constitutes direct
      or contributory patent infringement, then any patent licenses
      granted to You under this License for that Work shall terminate
      as of the date such litigation is filed.

   4. Redistribution. You may reproduce and distribute copies of the
      Work or Derivative Works thereof in any medium, with or without
      modifications, and in Source or Object form, provided that You
      meet the following conditions:

      (a) You must give any other recipients of the Work or
          Derivative Works a copy of this License; and

      (b) You must cause any modified files to carry prominent notices
          stating that You changed the files; and

      (c) You must retain, in the Source form of any Derivative Works
          that You distribute, all copyright, patent, trademark, and
          attribution notices from the Source form of the Work,
          excluding those notices that do not pertain to any part of
          the Derivative Works; and

      (d) If the Work includes a "NOTICE" text file as part of its
          distribution, then any Derivative Works that You distribute must
          include a readable copy of the attribution notices contained
          within such NOTICE file, excluding those notices that do not
          pertain to any part of the Derivative Works, in at least one
          of the following places: within a NOTICE text file distributed
          as part of the Derivative Works; within the Source form or
          documentation, if provided along with the Derivative Works; or,
          within a display generated by the Derivative Works, if and
          wherever such third-party notices normally appear. The contents
          of the NOTICE file are for informational purposes only and
          do not modify the License. You may add Your own attribution
          notices within Derivative Works that You distribute, alongside
          or as an addendum to the NOTICE text from the Work, provided
          that such additional attribution notices cannot be construed
          as modifying the License.

      You may add Your own copyright statement to Your modifications and
      may provide additional or different license terms and conditions
      for use, reproduction, or distribution of Your modifications, or
      for any such Derivative Works as a whole, provided Your use,
      reproduction, and distribution of the Work otherwise complies with
      the conditions stated in this License.

   5. Submission of Contributions. Unless You explicitly state otherwise,
      any Contribution intentionally submitted for inclusion in the Work
      by You to the Licensor shall be under the terms and conditions of
      this License, without any additional terms or conditions.
      Notwithstanding the above, nothing herein shall supersede or modify
      the terms of any separate license agreement you may have executed
      with Licensor regarding such Contributions.

   6. Trademarks. This License does not grant permission to use the trade
      names, trademarks, service marks, or product names of the Licensor,
      except as required for reasonable and customary use in describing the
      origin of the Work and reproducing the content of the NOTICE file.

   7. Disclaimer of Warranty. Unless required by applicable law or
      agreed to in writing, Licensor provides the Work (and each
      Contributor provides its Contributions) on an "AS IS" BASIS,
      WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or
      implied, including, without limitation, any warranties or conditions
      of TITLE, NON-INFRINGEMENT, MERCHANTABILITY, or FITNESS FOR A
      PARTICULAR PURPOSE. You are solely responsible for determining the
      appropriateness of using or redistributing the Work and assume any
      risks associated with Your exercise of permissions under this License.

   8. Limitation of Liability. In no event and under no legal theory,
      whether in tort (including negligence), contract, or otherwise,
      unless required by applicable law (such as deliberate and grossly
      negligent acts) or agreed to in writing, shall any Contributor be
      liable to You for damages, including any direct, indirect, special,
      incidental, or consequential damages of any character arising as a
      result of this License or out of the use or inability to use the
      Work (including but not limited to damages for loss of goodwill,
      work stoppage, computer failure or malfunction, or any and all
      other commercial damages or losses), even if such Contributor
      has been advised of the possibility of such damages.

   9. Accepting Warranty or Additional Liability. While redistributing
      the Work or Derivative Works thereof, You may choose to offer,
      and charge a fee for, acceptance of support, warranty, indemnity,
      or other liability obligations and/or rights consistent with this
      License. However, in accepting such obligations, You may act only
      on Your own behalf and on Your sole responsibility, not on behalf
      of any other Contributor, and only if You agree to indemnify,
      defend, and hold each Contributor harmless for any liability
      incurred by, or claims asserted against, such Contributor by reason
      of your accepting any such warranty or additional liability.

   END OF TERMS AND CONDITIONS

   APPENDIX: How to apply the Apache License to your work.

      To apply the Apache License to your work, attach the following
      boilerplate notice, with the fields enclosed by brackets "[]"
      replaced with your own identifying information. (Don't include
      the brackets!)  The text should be enclosed in the appropriate
      comment syntax for the file format. We also recommend that a
      file or class name and description of purpose be included on the
      same "printed page" as the copyright notice for easier
      identification within third-party archives.

   Copyright 2019-2026 Binomial LLC

   Licensed under the Apache License, Version 2.0 (the "License");
   you may not use this file except in compliance with the License.
   You may obtain a copy of the License at

       http://www.apache.org/licenses/LICENSE-2.0

   Unless required by applicable law or agreed to in writing, software
   distributed under the License is distributed on an "AS IS" BASIS,
   WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
   See the License for the specific language governing permissions and
   limitations under the License.
```

---

## MikkTSpace

`geometries/mikktspace.mojo` ports Morten S. Mikkelsen's `mikktspace.c`,
which three.js's `computeMikkTSpaceTangents` runs as a WebAssembly build.
The port is an altered version of that source: it is written in Mojo, and
it leaves out the paths for quads. Its notice:

```
Copyright (C) 2011 by Morten S. Mikkelsen

This software is provided 'as-is', without any express or implied
warranty.  In no event will the authors be held liable for any damages
arising from the use of this software.

Permission is granted to anyone to use this software for any purpose,
including commercial applications, and to alter it and redistribute it
freely, subject to the following restrictions:

1. The origin of this software must not be misrepresented; you must not
   claim that you wrote the original software. If you use this software
   in a product, an acknowledgment in the product documentation would be
   appreciated but is not required.
2. Altered source versions must be plainly marked as such, and must not be
   misrepresented as being the original software.
3. This notice may not be removed or altered from any source distribution.
```

---

## github-slugger

<https://github.com/Flet/github-slugger>

`tools/doc_lint.mojo` embeds the code point ranges that github-slugger
2.0.0's `regex.js` removes from a heading anchor, at commit
`3461c4350868329c8530904d170358bca1d31448`. The link check uses them to
build anchors as GitHub does. github-slugger is distributed under the ISC
License, reproduced below.

```
ISC License

Copyright (c) 2015, Dan Flettre <fletd01@yahoo.com>

Permission to use, copy, modify, and/or distribute this software for any
purpose with or without fee is hereby granted, provided that the above
copyright notice and this permission notice appear in all copies.

THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES
WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF
MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY
SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN ACTION
OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF OR IN
CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.
```

---

## earcut

<https://github.com/mapbox/earcut>

`geometries/earcut.mojo` ports earcut 3.0.1, the copy that three.js keeps in
`src/extras/lib/earcut.js`. earcut is distributed under the ISC License,
reproduced below.

```
ISC License

Copyright (c) 2024, Mapbox

Permission to use, copy, modify, and/or distribute this software for any purpose
with or without fee is hereby granted, provided that the above copyright notice
and this permission notice appear in all copies.

THE SOFTWARE IS PROVIDED "AS IS" AND ISC DISCLAIMS ALL WARRANTIES WITH REGARD TO
THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS.
IN NO EVENT SHALL ISC BE LIABLE FOR ANY SPECIAL, DIRECT, INDIRECT, OR
CONSEQUENTIAL DAMAGES OR ANY DAMAGES WHATSOEVER RESULTING FROM LOSS OF USE, DATA
OR PROFITS, WHETHER IN AN ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION,
ARISING OUT OF OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.
```

---

## fflate

<https://github.com/101arrowz/fflate>

`render/deflate.mojo` ports the DEFLATE compressor of fflate 0.8.2, the copy
that three.js keeps in `examples/jsm/libs/fflate.module.js`. Its Huffman code
limit comes from UZIP.js, as fflate notes. fflate is distributed under the MIT
License, reproduced below.

```
MIT License

Copyright (c) 2023 Arjun Barrett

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
```

---

## procedural-animals

<https://github.com/majidmanzarpour/threejs-procedural-animals>

`extensions/animals/` ports procedural-animals' signed distance field
sculpts, rigs, seeded variation, proportion warps, coat palettes and eye
specifications. `extensions/sdf/` ports its distance-field primitives and
smooth unions (`core/sdf/sdf.js`), its surface-nets mesher
(`core/sdf/mesher.js`) and its sculpt helpers, such as `ellY` and `tube`.
Both carry this notice. procedural-animals is Copyright (c) 2026 Majid Manzarpour
and procedural-animals contributors and is distributed under the MIT
License, reproduced in full below.

Anyone may obtain procedural-animals directly from its authors under the MIT
License. The noncommercial restriction in ThreeMojo's own license applies only
to ThreeMojo's code and has no effect whatsoever on your rights in
procedural-animals.

```
MIT License

Copyright (c) 2026 Majid Manzarpour and procedural-animals contributors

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
```

## Clearwater

<https://github.com/Aureliengmz/clearwater>

`extensions/water/` ports Clearwater's shallow-water spectrum, ripple
equation, refracted-grid caustics, water optics and lens-diffraction glare.
`assets/pebbles.jpg` is Clearwater's pebble photograph. Clearwater is
Copyright (c) 2026 Lumaris and is distributed under the MIT License,
reproduced in full below.

Anyone may obtain Clearwater directly from its authors under the MIT License.
The noncommercial restriction in ThreeMojo's own license applies only to
ThreeMojo's code and has no effect whatsoever on your rights in Clearwater.

```
MIT License

Copyright (c) 2026 Lumaris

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
```

---

## Tomatoes scan

<https://superspl.at/scene/2826d2c0>

`assets/tomatoes/tomatoes.v4.spz` is a Gaussian splat scan of three tomatoes
on a slate. Grail made it on a DIY automated rig and published it under the
Creative Commons Attribution 4.0 license. The file is the one that three.js
ships as `examples/models/spz/tomatoes.v4.spz`. It is not changed. The scan is
separate from ThreeMojo's code and from three.js's MIT-licensed source.

Credit Grail, link the [source](https://superspl.at/scene/2826d2c0) and the
[CC BY 4.0 license](https://creativecommons.org/licenses/by/4.0/), and say if
you change the file, when you share the scan or a render that uses it. The
[asset credit](assets/tomatoes/ATTRIBUTION.md) holds the wording. ThreeMojo's
code license does not replace or restrict this asset license.

---

## Barlow

<https://github.com/jpt/barlow>

`assets/fonts/barlow/BarlowSemiCondensed-SemiBold.ttf` is Barlow Semi
Condensed SemiBold, Copyright 2017 The Barlow Project Authors. It is
licensed under the SIL Open Font License 1.1, whose text is in
`assets/fonts/barlow/OFL.txt`. The file is the one in the Google Fonts
repository. It is not changed. `assets/fonts/make_hud_font.py` turns its
glyphs into the signed distance fields of
`extensions/village/hud_font.mojo`, which the game's display draws with.
That file is a work derived from the font, under the same license.

The font is separate from ThreeMojo's code. Keep the license with the font
and with the derived file when you share them. Do not sell the font by
itself. The name "Barlow" is not reserved.

---

## Draco

<https://github.com/google/draco>

`loaders/draco.mojo`, `loaders/draco_buffer.mojo`, `loaders/draco_mesh.mojo`,
`loaders/draco_attributes.mojo` and `loaders/draco_kd_tree.mojo` port the
decoder of Draco 1.5.6, the version whose WebAssembly build three.js keeps in
`examples/jsm/libs/draco/`: the decoder buffer, the rANS and bit decoders, the
Edgebreaker, sequential and KD-tree decoders, the corner tables and
traversers, the prediction schemes and their transforms, and the quantization
and octahedron transforms. The port is a translation to Mojo and changes the
code: it reads bitstreams 2.2 and 2.3 only, and it refuses malformed data with
an error where the original returns false or reads on.
`exporters/draco.mojo`, `exporters/draco_writer.mojo`,
`exporters/draco_connectivity.mojo`, `exporters/draco_predict.mojo` and
`exporters/draco_kd_tree.mojo` port the encoder of the same version, which
three.js's `DRACOExporter` runs from the `draco3d` package: the encoder buffer,
the rANS, bit and symbol encoders with their entropy estimates, the corner
tables, the Edgebreaker and sequential encoders with the standard and valence
traversals, the traversers, the prediction scheme encoders and their
transforms, the quantization and octahedron transforms, value and point
deduplication, and the KD-tree encoder. Draco is distributed
under the Apache License 2.0, reproduced in full under Basis Universal above,
with this notice at the head of each source file:

```
Copyright 2016 The Draco Authors.

Licensed under the Apache License, Version 2.0 (the "License");
you may not use this file except in compliance with the License.
You may obtain a copy of the License at

     http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.
```

The test files under `assets/draco/` were written by the Draco 1.5.7 encoder,
built from its source, and some were then changed by hand. The files under
`assets/draco/export/` were written by three.js's `DRACOExporter` with the
Draco 1.5.6 encoder of the `draco3d` package.

---

## musl

<https://musl.libc.org>

`exporters/draco_log2.mojo` ports `src/math/log2.c` and
`src/math/log2_data.c` of musl 1.2.2, which Emscripten links into Draco's
WebAssembly encoder. The port is a translation to Mojo of the code path
without fused multiply-add, with the same tables. These files carry this
notice:

```
Copyright (c) 2018, Arm Limited.
SPDX-License-Identifier: MIT
```

They are distributed under the MIT License:

```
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
```

---

## Arm Optimized Routines

<https://github.com/ARM-software/optimized-routines>

`extensions/numerics/libm.mojo` ports `math/pow.c` and `math/log.c` of
Arm's optimized routines, commit 9a0d5027, which glibc compiles as its
`pow` and `log`. `extensions/numerics/libm_data.mojo` holds the values of
`math/pow_log_data.c`, `math/exp_data.c` and `math/log_data.c`. The port
follows the build of glibc with fused multiply-add. These files carry this
notice:

```
Copyright (c) 2018, Arm Limited.
SPDX-License-Identifier: MIT OR Apache-2.0 WITH LLVM-exception
```

The project uses them under the MIT License:

```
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
```

---

## SculptGL

<https://github.com/stephomi/sculptgl>

`geometries/sculptor.mojo`, `geometries/sculptor_mesh.mojo`,
`geometries/sculptor_tools.mojo` and `geometries/sculptor_utils.mojo` port
three.js's `Sculptor`, which three.js adapts from SculptGL by Stéphane Ginier.
SculptGL is distributed under the MIT License, reproduced below.

```
MIT License

Copyright (c) 2019 Stéphane GINIER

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
```

---

## AMD TressFX

<https://github.com/GPUOpen-Effects/TressFX>

`extensions/humanoid/skeleton/head/hair/groom.mojo` ports TressFX's follow
strands, `TressFXAsset::GenerateFollowHairs`: each follower keeps an offset
from its guide that widens toward the tip. The Mojo implementation is original
work. TressFX is distributed under the MIT License, reproduced below.

`assets/hair/mohawk.bin` is the crest of Ratboy's mohawk, TressFX's sample
hair `Ratboy_mohawk.tfx`, as `tools/hair_style.mojo` converts it: the strands
from the brow to the nape, narrowed and laid on a human cranium. The sample is
distributed under the same MIT License. The pinned TressFX 4.1
[license file](https://github.com/GPUOpen-Effects/TressFX/blob/6957058e29dceb25a0c2a82849bb892f3d9fbce5/license.txt)
states copyright 2020 Advanced Micro Devices, Inc.
The exact source and recipe are in `assets/converted-asset-manifest.json`.

```
Copyright (c) 2020 Advanced Micro Devices, Inc. All rights reserved.

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.  IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
THE SOFTWARE.
```

---

## Frostbitten Hair WebGPU

<https://github.com/Scthe/frostbitten-hair-webgpu>

`extensions/humanoid/skeleton/head/hair/shading.mojo` ports Frostbitten's
strand-space hair shading: Marschner's R, TT and TRT lobes as Brian Karis fit
them, Kajiya and Kay's diffuse, the fake multiple scattering, and the
Beer-Lambert falloff with depth. `simulation.mojo` beside it ports its hair
simulation: Verlet integration with friction, gravity and gusting wind, and the
length, global shape, local shape and distance-field collision constraints,
with its defaults. The Mojo implementation is original work.
Frostbitten Hair WebGPU is distributed under the MIT License, reproduced
below.

```
The MIT License (MIT)

Copyright (c) 2024 Marcin Matuszczyk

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
```

---

## Sintel's hair

<https://durian.blender.org/sharing/>

`assets/hair/layered.bin` is Sintel's hair from Sintel Lite 2.57b by
BenDansie, as frostbitten-hair-webgpu exports it
(`SintelHairOriginal-sintel_hair.16points.tfx`) and `tools/hair_style.mojo`
converts it: each strand kept as offsets from its root on a fitted cranium, so
it can be laid on any head. The character Sintel is (c) copyright Blender
Foundation | durian.blender.org, licensed under the Creative Commons
Attribution 3.0 License, <https://creativecommons.org/licenses/by/3.0/>.
The [Sintel Lite author page](https://blendswap.com/blend/2847) states this
license. The pinned
[exporter README](https://github.com/Scthe/frostbitten-hair-webgpu/blob/4478dd129525ff7db92978178b55f760716cbd72/README.md)
identifies the model and its author. The manifest records the exact exported
TFX bytes and the conversion recipe. The software repository's MIT license
does not replace this model license.

---

## ICT FaceKit

<https://github.com/USC-ICT/ICT-FaceKit>

`assets/face/ict_face.bin` is the ICT Face Model Light of USC's Institute for
Creative Technologies, converted by `tools/ict_face_model.mojo`: its generic
neutral mesh, its texture coordinates, its first sixty identity modes and its
expression shapes, with the skin's triangles, edges and holes worked out from
the mesh. `extensions/humanoid/skeleton/head/face_model.mojo` reads
it; the Mojo implementation is original work. Only the Light model is used,
which ICT-FaceKit releases under the MIT License, reproduced below. ICT's Full
face model, under a different license, is not used.
The manifest pins all 118 consumed OBJ files and the upstream
[license](https://github.com/USC-ICT/ICT-FaceKit/blob/da5f95a607f5e6b37755b38d3385d7f2853732e5/LICENSE)
and README at the same immutable revision.

```
MIT License

Copyright (c) 2020 USC Institute for Creative Technologies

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
```

---

## Scope note

The `coverage/` directory — the line, branch, condition, and MC-DC coverage
tooling — is entirely original work with no three.js lineage. It is covered by
ThreeMojo's own license alone.

The Mojo toolchain and standard library are products of Modular Inc. and are
not redistributed by this project; they are installed separately by the user
under Modular's own terms.

---

## CARLA

<https://github.com/carla-simulator/carla>

`extensions/carla/` ports CARLA's `geom::Rotation` and `geom::Transform`
math, its OpenDRIVE plan-view geometry, lane transforms and lane meshes, its
depth and CityScapes palette encodings, and its ray-cast LiDAR model, from
`LibCarla` and from the sensor, walker and vehicle sources of CARLA's
simulator plugin, at commit `1360bb9`. The Mojo implementation is
original work. No game-engine source code is ported. The spiral is integrated here with
Gauss-Legendre quadrature; CARLA's third-party odrSpiral code is not
included. CARLA is distributed under the MIT License, reproduced in full
below.

Anyone may obtain CARLA directly from its authors under the MIT License. The
noncommercial restriction in ThreeMojo's own license applies only to
ThreeMojo's code and has no effect whatsoever on your rights in CARLA.

```
MIT License

Copyright (c) 2024 Computer Vision Center (CVC) at the Universitat Autonoma de
Barcelona (UAB).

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
```

## WarpFactory

<https://github.com/NerdsWithAttitudes/WarpFactory>

`extensions/warp/` ports WarpFactory's metrics, its finite-difference
solver for the stress-energy tensor, its Eulerian frame transfer, energy
conditions, metric scalars, momentum flow lines and red-blue color map,
from the MATLAB sources at commit `03b10cb`. The Mojo implementation is
original work; the formulas and the order of their terms follow
WarpFactory's. `tests/test_warp_metrics.mojo` copies WarpFactory's Lentz
region tests as an oracle. `docs/warpfactory-parity/shims/` holds three
WarpFactory files, `verifyTensor.m`, `getEulerianTransformationMatrix.m`
and `getEvenPointsOnSphere.m`, each changed only so that GNU Octave can
run it, and `docs/warpfactory-parity/reference.txt` holds values that
WarpFactory computed. WarpFactory is distributed under the MIT License,
reproduced in full below.

Anyone may obtain WarpFactory directly from its authors under the MIT
License. The noncommercial restriction in ThreeMojo's own license applies
only to ThreeMojo's code and has no effect whatsoever on your rights in
WarpFactory.

```
MIT License

Copyright (c) 2023 Christopher Helmerich & Jared Fuchs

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
```

## NVIDIA Streamline

<https://github.com/NVIDIA-RTX/Streamline>

`extensions/streamline/` follows the public interface of Streamline 2.14.16
for DLSS Super Resolution and DLSS Ray Reconstruction: the names and numeric
values of the enumerators and the fields of `sl_dlss.h`, `sl_dlss_d.h` and
`sl_consts.h`, and the rules of the programming guides for those features.
No Streamline source code, header, library or binary is included or
redistributed. The Mojo implementation is original work.

Streamline is distributed under the license in its repository
(`license.txt`, Copyright (c) 2023 NVIDIA Corporation). The DLSS runtime that
Streamline loads is a separate NVIDIA product. This project does not include
it. Anyone who builds a program on it must follow NVIDIA's terms for it.

## CARLA content assets

The optional cache uses 47 converted CARLA content entries: 41 vehicles and
six towns. These are separate from CARLA's MIT-licensed source code.
`assets/carla/manifest.json` records each asset's author, source, CC BY 4.0
license, conversion changes and pinned archive checksum.

Credit the CARLA Team (Computer Vision Center), link the source and
[CC BY 4.0 license](https://creativecommons.org/licenses/by/4.0/), and keep
the conversion notices when sharing these assets or renders that use them.
The generated [asset attribution catalog](assets/carla/ATTRIBUTION.md)
contains the per-entry credits, including changes. It also credits the
11 CC0 assets as a courtesy. The catalog does not assert that every asset
appears in a particular image.

The CARLA gallery targets write a `.credits.md` file beside each gallery.
Keep that file with the gallery and its component images. Direct example
runs must generate credits as described in [CARLA assets](docs/wiki/CARLA-assets.md).
ThreeMojo's code license does not replace or restrict these asset licenses.

Upstream separates the code and content licenses in the
[CARLA 0.9.16 README](https://github.com/carla-simulator/carla/blob/0.9.16/README.md#licenses).

## Fast Quadric Mesh Simplification

`extensions/carla/simplification.mojo` ports the simplifier in CARLA
0.9.16's `LibCarla/source/third-party/simplify/Simplify.h`. That source
credits Sven Forstmann (2014), under the MIT License. The upstream project
also publishes the notice below. These notices apply to the ported
simplifier independently of CARLA's CVC notice.

Sources:
- https://github.com/carla-simulator/carla/blob/0.9.16/LibCarla/source/third-party/simplify/Simplify.h
- https://github.com/sp4cerat/Fast-Quadric-Mesh-Simplification/blob/master/LICENSE.md

Copyright (C) 2014 Sven Forstmann

Copyright © 2015-2019 Spacerat and contributors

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

---

## SDL

<https://github.com/libsdl-org/SDL>

`extensions/gamepad/` is an altered version of the gamepad subsystem of SDL
3.2.24: `src/joystick/SDL_gamepad.c`, `SDL_gamepad_db.h`, `SDL_joystick.c`,
`controller_type.c`, `controller_list.h`, `linux/SDL_sysjoystick.c`,
`emscripten/SDL_sysjoystick.c`, `hidapi/SDL_hidapijoystick.c`,
`hidapi/SDL_hidapi_ps4.c`, `hidapi/SDL_hidapi_ps5.c`,
`hidapi/SDL_hidapi_switch.c`, `hidapi/SDL_hidapi_xboxone.c`,
`src/core/linux/SDL_evdev_capabilities.c`, `src/SDL_guid.c`,
`src/SDL_utils.c` and `src/stdlib/SDL_crc16.c`. It is a translation from C to
Mojo and is not the original software. Each ported file repeats the notice
below. `controller_list.h` is Copyright (C) Valve Corporation, under the same
terms.

```
Simple DirectMedia Layer
Copyright (C) 1997-2025 Sam Lantinga <slouken@libsdl.org>

This software is provided 'as-is', without any express or implied
warranty.  In no event will the authors be held liable for any damages
arising from the use of this software.

Permission is granted to anyone to use this software for any purpose,
including commercial applications, and to alter it and redistribute it
freely, subject to the following restrictions:

1. The origin of this software must not be misrepresented; you must not
   claim that you wrote the original software. If you use this software
   in a product, an acknowledgment in the product documentation would be
   appreciated but is not required.
2. Altered source versions must be plainly marked as such, and must not be
   misrepresented as being the original software.
3. This notice may not be removed or altered from any source distribution.
```

## splat-transform

<https://github.com/playcanvas/splat-transform>

`extensions/scan/sog.mojo` reads the SOG format as `readSog` in
`@playcanvas/splat-transform` 3.10.1 reads it, and decodes each field with
the same arithmetic. `assets/sog/make_sog.mjs` runs that package to write
the SOG test files. splat-transform is distributed under the MIT License,
reproduced below.

```
Copyright (c) 2011-2026 PlayCanvas Ltd.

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
```

## Scanned buildings

The scanned buildings are not in the repository. `tools/building_scans.mojo`
downloads them from SuperSplat into `.cache/building-scans/`.
`assets/building_scans/manifest.json` records each scan's author, scene
page, license and changes. The tool refuses any license other than CC BY 4.0
and CC0 1.0. Each scan is separate from ThreeMojo's code.

Credit the author, link the scene page and the license, and say what you
changed, when you share a scan or a render that uses it. The
[asset credit](assets/building_scans/ATTRIBUTION.md) holds the wording, and
`building_scans credits` prints it for the scans in a cache. ThreeMojo's code
license does not replace or restrict these asset licenses.

## NASA thermochemical data

<https://ntrs.nasa.gov/citations/19940013151>

`extensions/chemistry/catalog.mojo` holds NASA seven-coefficient polynomials
from B. J. McBride, S. Gordon and M. A. Reno, "Coefficients for Calculating
Thermodynamic and Transport Properties of Individual Species", NASA TM-4513,
1993. That report is a work of the United States government. The
coefficients were read, unchanged, from the conversion of that data that
Cantera 3.2 ships as `nasa_gas.yaml` and `nasa_condensed.yaml`
(<https://cantera.org>). Cantera is distributed under the BSD 3-Clause
License, reproduced in full below.

```
Copyright (c) 2001-2009, California Institute of Technology
All rights reserved.

Copyright (c) 2009 Sandia Corporation. Under the terms of
Contract AC04-94AL85000 with Sandia Corporation, the U.S. Government
retains certain rights in this software.

Copyright (c) 2011-2025, Cantera Developers.
All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are
met:

- Redistributions of source code must retain the above copyright
  notice, this list of conditions and the following disclaimer.

- Redistributions in binary form must reproduce the above copyright
  notice, this list of conditions and the following disclaimer in the
  documentation and/or other materials provided with the distribution.

- Neither the name of the California Institute of Technology, Sandia
  Corporation nor the names of other  contributors may be used to
  endorse or promote products derived from this software without
  specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
"AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```

---

## EPANET

<https://github.com/OpenWaterAnalytics/EPANET>

`extensions/epanet/` ports the hydraulic and water quality engine of OWA
EPANET 2.3.6, commit 57d8bd8ad60e89b57f2a1ac591f05c8e13589866.
`assets/epanet/Net1.inp`, `Net2.inp` and `Net3.inp` are the example
networks of that release. The `.expected` files in `assets/epanet/` are
outputs of the program, and `epanet_units.c` calls its functions. EPANET is
distributed under the MIT License, reproduced below with its list of
authors.

```
MIT License

Copyright (c) 2019 (See AUTHORS)

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice, list of authors, and this permission notice shall
be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

```
# Authors ordered alphabetically.

Authors with Contributions in the Public Domain:
Lewis Rossman <LRossman@cinci.rr.com>
Michael Tryby <tryby.michael@epa.gov>

Version 2.0
Lewis Rossman <LRossman@cinci.rr.com>

Authors with Contributions Subject to Copyright (see LICENSE):
Except where noted.

Version 2.1
Jinduan Chen <jinduan.uc@gmail.com>
Maurizio Cingi <mrzcng2@gmail.com>
Demetrios Eliades <eldemet@gmail.com>
Will Furnass <will@thearete.co.uk>
Milad Ghiami <milad.ghiami67@gmail.com>
Sam Hatchett <samhatchett@gmail.com>
Mike Kane <muke195@gmail.com>
Marios Kyriakou <mariosmsk@gmail.com>
Steffen Macke <sdteffen@sdteffen.de>
Angela Marchi <angela.marchi@adelaide.edu.au>
Bryant McDonnell <bemcdonnell@gmail.com>
Lew Rossman <LRossman@cinci.rr.com>
Elad Salomons <selad@optiwater.com>
Feng Shang <fengshang72@gmail.com>
Yunier Soad <yunier.soad@gmail.com>
Tom Taxon <tntaxon@anl.gov>
Michael Tryby <tryby.michael@epa.gov> (Contributions in the Public Domain)
James Uber <jim@citilogics.com>
Hyoungmin Woo <hyoungmin.woo@gmail.com>

Version 2.2
Demetrios Eliades <eldemet@gmail.com>
Sam Hatchett <samhatchett@gmail.com>
Abel Heinsbroek <mail@abelheinsbroek.nl>
Marios Kyriakou <mariosmsk@gmail.com>
Lewis Rossman <LRossman@cinci.rr.com>
Elad Salomons <selad@optiwater.com>
Markus Sunela <markus.sunela@fluidit.fi>
Michael Tryby <tryby.michael@epa.gov> (Contributions in the Public Domain)

Version 2.3
Luke Butler <lukepbutler@gmail.com>
Demetrios Eliades <eldemet@gmail.com>
Sam Hatchett <samhatchett@gmail.com>
Abel Heinsbroek <mail@abelheinsbroek.nl>
Robert Janke <janke.robert@epa.gov>
Marios Kyriakou <mariosmsk@gmail.com>
Corey McNeish
0tkl <tkl.zhaoqing@gmail.com>
Lewis Rossman <LRossman@cinci.rr.com>
Elad Salomons <selad@optiwater.com>
Alex Sinske
Sahand Tashak
Yu Chun Tsao
James Uber <jim@citilogics.com>
Oscar Vegas Niño <ovegas141279@gmail.com>
Dennis Zanutto <dennis.zanutto@kwrwater.nl>
```

## MODFLOW 6

<https://github.com/MODFLOW-ORG/modflow6>

`extensions/groundwater/` ports the groundwater flow (GWF) model and the
IMS solver of MODFLOW 6.9.0.dev0, commit 59d89e9f. The `expected.txt` files
in `assets/modflow/cases/` are outputs of that program. MODFLOW 6 is in the
public domain in the United States, and its authors waive copyright
worldwide through CC0 1.0 Universal. Its license and disclaimer follow.

The source of MODFLOW 6 bundles some libraries under other licenses, such as
BLAS, SPARSKIT and the reverse Cuthill-McKee ordering. The port copies no
code from them. Where the port needs one of their methods, it implements the
published algorithm.

```
License
=======

Unless otherwise noted, This project is in the public domain in the United
States because it contains materials that originally came from the United
States Geological Survey, an agency of the United States Department of
Interior. For more information, see the official USGS copyright policy at
https://www.usgs.gov/information-policies-and-instructions/copyrights-and-credits

Additionally, we waive copyright and related rights in the work
worldwide through the CC0 1.0 Universal public domain dedication.

Disclaimer
----------

This software is preliminary or provisional and is subject to revision. It is
being provided to meet the need for timely best science. The software has not
received final approval by the U.S. Geological Survey (USGS). No warranty,
expressed or implied, is made by the USGS or the U.S. Government as to the
functionality of the software and related material nor shall the fact of release
constitute any such warranty. The software is provided on the condition that
neither the USGS nor the U.S. Government shall be held liable for any damages
resulting from the authorized or unauthorized use of the software.
```

## Food4HealthyLife

<https://doi.org/10.1371/journal.pmed.1003889>

`extensions/nutrition/foods.mojo` holds the three diets and the hazard
ratios of the food groups from "Estimating impact of food choices on life
expectancy: A modeling study", by Lars T. Fadnes, Jan-Magnus Økland,
Øystein A. Haaland and Kjell Arne Johansson, PLOS Medicine 19(2), 2022,
e1003889. The article and its supporting information are under the Creative
Commons Attribution License 4.0:
<https://creativecommons.org/licenses/by/4.0/>. The port types the values
into tables, and interpolates across the empty cells. The tests hold values
of its Table 1, S2 Table and S3 Table.

## Studies of steps, exercise and sleep

`extensions/health/habits.mojo` holds the hazard ratios of the groups of three
studies:

- "Sleep regularity is a stronger predictor of mortality risk than sleep
  duration: A prospective cohort study", by Daniel P. Windred and others,
  Sleep 47(1), 2024, zsad253, <https://doi.org/10.1093/sleep/zsad253>. The
  article is under the Creative Commons Attribution License 4.0:
  <https://creativecommons.org/licenses/by/4.0/>. The port types the values
  of its Table 4, and interpolates between them.
- "Daily steps and all-cause mortality: a meta-analysis of 15 international
  cohorts", by Amanda E. Paluch and others, Lancet Public Health 7, 2022,
  <https://doi.org/10.1016/S2468-2667(21)00302-9>. The port cites its numbers.
- "Leisure time physical activity and mortality: a detailed pooled analysis of
  the dose-response relationship", by Hannah Arem and others, JAMA Internal
  Medicine 175, 2015, <https://doi.org/10.1001/jamainternmed.2015.0533>. The
  port cites its numbers.

`extensions/health/heart.mojo` holds the percentiles of VO2 max of
"Reference Standards for Cardiorespiratory Fitness Measured With
Cardiopulmonary Exercise Testing", by Leonard A. Kaminsky, Ross Arena and
Jonathan Myers, Mayo Clinic Proceedings 90, 2015,
<https://doi.org/10.1016/j.mayocp.2015.07.026>. The port cites its numbers.

`extensions/health/heart_risk.mojo` holds the coefficients of the base model
of "Development and Validation of the American Heart Association's PREVENT
Equations", by Sadiya S. Khan and others, Circulation 149, 2024,
<https://doi.org/10.1161/CIRCULATIONAHA.123.067626>. The port cites its
numbers. They were compared with pyprevent 0.1.7 and cvd-risk 2.1.2, both under
the MIT License. The port has no code of them.

`extensions/health/blood_pressure.mojo` and `extensions/nutrition/dash.mojo`
cite numbers of the studies that their first lines name.

`assets/nutrition/foods.csv` holds data of "FoodData Central: SR Legacy", U.S.
Department of Agriculture, Agricultural Research Service, 2019,
<https://fdc.nal.usda.gov>. They are in the public domain under CC0 1.0.
`tools/make_foods.mojo` makes the file. `extensions/health/lab_tests.mojo`
cites the limits of the guidelines that its first lines name.

Apple Watch and Apple Health are trademarks of Apple Inc. This project has no
link with Apple.

## USDA National Nutrient Database

`extensions/nutrition/digestion.mojo` and
`extensions/nutrition/requirements.mojo` hold the values of 15 foods from the
USDA National Nutrient Database for Standard Reference, release 28 (2015), of
the Agricultural Research Service. It is in the public domain.

`extensions/nutrition/molecules.mojo`, `extensions/nutrition/harm.mojo` and
the amino acids in `extensions/nutrition/requirements.mojo` hold values of the
later release, USDA SR Legacy (April 2018), from FoodData Central. It is in the
public domain too.

## United States life tables

`extensions/nutrition/life_table.mojo` holds the probabilities of death of
"United States Life Tables, 2024", National Vital Statistics Reports 75(5),
2026, from the National Center for Health Statistics. It is in the public
domain. The Centers for Disease Control and Prevention does not endorse this
project.

## bw

<https://github.com/INSP-RH/bw>

`extensions/nutrition/body_weight.mojo` is original code for the model of
Hall and others, 2011. It takes the parameters and the equations from the
source of bw.

```
MIT License

Copyright (c) 2018 Instituto Nacional de Salud Pública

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
```

## simglucose

<https://github.com/jxx123/simglucose>

`average_adult_gut` in `extensions/nutrition/meal.mojo` holds the means of
gut parameters over the ten adults of the patient file of simglucose. The
code is original.

```
MIT License

Copyright (c) 2017 Jinyu Xie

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
```

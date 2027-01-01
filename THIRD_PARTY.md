# 오픈소스 표시

이 게임의 일부 셰이더는 아래 오픈소스에서 방식을 옮겼다.

## Terrain3D

- 주소: https://github.com/TokisanGames/Terrain3D
- 쓴 곳: `render/shaders/terrain.gdshader`

```
MIT License

Copyright (c) 2023-2026 Cory Petkovsek, Roope Palmroos, and Contributors.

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

## Waterways

- 주소: https://github.com/Arnklit/Waterways
- 쓴 곳: `render/shaders/water.gdshader`

```
MIT License

Copyright (c) 2021 Kasper Arnklit Frandsen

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

## GodotGrass

- 주소: https://github.com/2Retr0/GodotGrass
- 쓴 곳: `render/shaders/terrain.gdshader (생각만 참고)`

```
MIT License

Copyright (c) 2024 Ethan Truong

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

## godot-rust (gdext)

- 주소: https://github.com/godot-rust/gdext (버전 0.5.6, https://crates.io/crates/godot/0.5.6)
- 쓴 곳: `native/bion_animals.dll`. 동물 계산을 하는 Rust 라이브러리에 고치지 않고 함께 묶었다.
- 라이선스: Mozilla Public License 2.0. 전문은 https://www.mozilla.org/MPL/2.0/ 에 있다. godot-rust의 원본은 위 두 주소에서 받을 수 있다.
- 이 게임이 쓴 Rust 코드는 `native/animals/`에 있다.

## glam

- 주소: https://github.com/bitshifter/glam-rs
- 쓴 곳: `native/bion_animals.dll` (godot-rust가 쓴다)

```
MIT License

Permission is hereby granted, free of charge, to any
person obtaining a copy of this software and associated
documentation files (the "Software"), to deal in the
Software without restriction, including without
limitation the rights to use, copy, modify, merge,
publish, distribute, sublicense, and/or sell copies of
the Software, and to permit persons to whom the Software
is furnished to do so, subject to the following
conditions:

The above copyright notice and this permission notice
shall be included in all copies or substantial portions
of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF
ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED
TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A
PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT
SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY
CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION
OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR
IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
DEALINGS IN THE SOFTWARE.
```

## Rust 표준 라이브러리

- 주소: https://github.com/rust-lang/rust
- 쓴 곳: `native/bion_animals.dll`
- 라이선스: MIT 또는 Apache License 2.0. 저작권은 The Rust Project contributors에게 있다. 전문은 https://github.com/rust-lang/rust/blob/master/LICENSE-MIT 와 LICENSE-APACHE에 있다.

## Mesh2Motion/mesh2motion-app
https://github.com/Mesh2Motion/mesh2motion-app

The look-around, cautious-walk and sitting motions (`idle-listening`, `confused`, `walk-cautious`, `sitting-idle`, `sitting-writing`) in `assets/models/player_moves_look.glb`, the swimming motions (`swim-idle`, `swim-fwd`, `swim-2`) in `assets/models/player_moves_swim.glb`, the crouch, kneel and pick-up motions in `assets/models/player_moves_crouch.glb` and the walk, jog, run and walk-back motions in `assets/models/player_lod0.glb` and `player_lod1.glb` were adapted from Mesh2Motion animations (commit 342da149). The animations are released under CC0 1.0 Universal (public domain dedication): https://creativecommons.org/publicdomain/zero/1.0/

# PSG2
PSG/SSG/SID/DCSGサウンドドライバ　MSX FM-7/77AV C64 PC-9801 PC-8801 X1 MZ-1500 Pyxel

Gemini/Grok(一部)/Google AI検索と作成した1/60s前提のサウンドドライバです。 開発中です。BASICやOSからの起動では無くイメージへの直接組み込みを想定しています。簡単な機能のみです。実機での動作は未保証です。旧PSGリポジトリ等との互換性はありません。

License: MIT-0（表記不要・改造自由の叩き台）

・[MML](MML) コンバータ　gcc等でコンパイルしてください。音長の補正やトラック同期はしないのでテンポはT120、T180を推奨します。使用方法はヘルプを見てください。基本的には --c-arrayの相対アドレス指定で使ってください。

・[MSX](MSX)(Z80) llvm-z80使用

・[FM-7/77AV](FM7)(MC6809) llvm-mc6809使用

・[C64](C64)(SID)(MOS6502) llvm-mos使用

・[PC-9801](PC98)(8086) gcc-ia16使用

・[PC-8801](PC88)(Z80) llvm-z80使用

・[X1](X1)(Z80) llvm-z80使用

・[MZ-1500](MZ1500)(Z80)(DCSG) llvm-z80使用

・[Pyxel](PYXEL)　MMLコンバータで出力した--c-arrayの形式を再生します。

仕様・構想については[spec.txt](spec.txt)を参照してください。FMドライバはFMDRV3リポジトリに分けました。

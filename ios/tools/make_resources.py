#!/usr/bin/env python3
"""Готовит ресурсы интерфейса DX для iOS из ресурсов Android-версии: тексты (ru/en), значки, шрифт, логотип.
Запуск из корня репозитория: python3 ios/tools/make_resources.py (нужны cairosvg и Pillow). Результат — ios/resources/dx."""
import json, os, re, shutil
import xml.etree.ElementTree as ET

import cairosvg
from PIL import Image

RES = 'app_mojo/src/main/res'
OUT = 'ios/resources/dx'
A = '{http://schemas.android.com/apk/res/android}'
EXTRA = ['mcl_tab_wiki', 'mcl_option_customcontrol', 'mcl_setting_veroption_release', 'mcl_setting_veroption_snapshot',
         'mcl_setting_veroption_oldalpha', 'mcl_setting_veroption_oldbeta', 'mcl_setting_veroption_installed',
         'main_share_logs', 'main_install_jar_file', 'main_add_account', 'mcl_button_open_directory',
         'mcl_button_social_media', 'profiles_latest_release', 'profiles_latest_snapshot']


def unescape(s):
    s = re.sub(r'\s*\n\s*', ' ', s).strip()
    if len(s) > 1 and s[0] == '"' == s[-1]:
        s = s[1:-1]
    s = re.sub(r'\\u([0-9a-fA-F]{4})', lambda m: chr(int(m.group(1), 16)), s)
    return s.replace('\\n', '\n').replace("\\'", "'").replace('\\"', '"').replace('\\@', '@').replace('\\?', '?')


def strings(lang):
    out = {}
    for name in ('strings.xml', 'dx_strings.xml'):
        for e in ET.parse(f'{RES}/values{lang}/{name}').getroot():
            key = e.get('name')
            if key.startswith('dx_') or key in EXTRA:
                if e.tag == 'string':
                    out[key] = unescape(''.join(e.itertext()))
    return out


def icon(name, src, size):
    root = ET.parse(f'{RES}/drawable/{src}.xml').getroot()
    w, h = root.get(A + 'viewportWidth'), root.get(A + 'viewportHeight')
    svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{size}" height="{size}" viewBox="0 0 {w} {h}">']

    def walk(node, fill):
        for e in node:
            if e.tag == 'path':
                color = e.get(A + 'fillColor') or '#00000000'
                if color.startswith('@'):
                    color = '#FFFFFF'
                alpha = float(e.get(A + 'fillAlpha') or 1)
                if len(color) == 9:
                    alpha *= int(color[1:3], 16) / 255
                    color = '#' + color[3:]
                rule = 'evenodd' if e.get(A + 'fillType') == 'evenOdd' else 'nonzero'
                svg.append(f'<path fill="{color}" fill-opacity="{alpha:g}" fill-rule="{rule}" d="{e.get(A + "pathData")}"/>')
            elif e.tag == 'group':
                t = f'translate({e.get(A + "translateX") or 0},{e.get(A + "translateY") or 0}) ' \
                    f'scale({e.get(A + "scaleX") or 1},{e.get(A + "scaleY") or 1})'
                svg.append(f'<g transform="{t}">')
                walk(e, fill)
                svg.append('</g>')
    walk(root, None)
    svg.append('</svg>')
    cairosvg.svg2png(''.join(svg).encode(), write_to=f'{OUT}/icons/{name}.png', output_width=size, output_height=size)


def main():
    os.makedirs(f'{OUT}/icons', exist_ok=True)
    over = json.load(open('ios/tools/strings_ios.json', encoding='utf-8'))
    en, ru = strings(''), strings('-ru')
    for key, (r, e) in over.items():
        ru[key], en[key] = r, e
    for k, v in en.items():
        ru.setdefault(k, v)
    for lang, table in (('ru', ru), ('en', en)):
        with open(f'{OUT}/strings-{lang}.json', 'w', encoding='utf-8') as f:
            json.dump(dict(sorted(table.items())), f, ensure_ascii=False, indent=0)
    px = {'speed': 'speed', 'renderer': 'image_renderer', 'java': 'java', 'mods': 'data_import', 'bench': 'zap',
          'settings': 'sliders', 'core': 'experiment', 'runtime': 'runtime_mgr', 'packs': 'file_dl', 'gamepad': 'gamepad',
          'jar': 'java_run', 'folder': 'folder', 'log': 'sharelog', 'book': 'book', 'edit': 'edit'}
    for name, src in px.items():
        icon(name, 'ic_px_' + src, 96)
    icon('github', 'ic_social_media', 96)
    icon('play', 'dx_ic_play', 96)
    for name in ('fabric', 'quilt', 'forge', 'neoforge'):
        Image.open(f'{RES}/drawable/ic_{name}.webp').convert('RGBA').resize((144, 144)).save(f'{OUT}/icons/{name}.png')
    shutil.copy(f'{RES}/drawable-nodpi/dx_logo.png', f'{OUT}/icons/logo.png')
    shutil.copy(f'{RES}/font/noto_sans_bold.ttf', f'{OUT}/NotoSans-Bold.ttf')


main()

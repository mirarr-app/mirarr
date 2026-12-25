@TestOn('vm')
library;

import 'dart:convert';

import 'package:Mirarr/moviesPage/functions/f2m_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('F2M new download markup', () {
    test('parses movie fdl download lists with localized sizes', () {
      const html = '''
<section id="downloads">
  <div class="fdl">
    <div class="fdl-top">
      <div class="fdl-tabs">
        <button class="fdl-tab" id="fdl-t-dub" data-type="dub" aria-controls="fdl-p-dub">دوبله فارسی</button>
        <button class="fdl-tab" id="fdl-t-sub" data-type="sub" aria-controls="fdl-p-sub">زیرنویس چسبیده</button>
      </div>
      <p class="fdl-info">مدت <b>۸۹ دقیقه</b>، بدون حذفیات</p>
    </div>
    <div class="fdl-list" id="fdl-p-dub">
      <section class="fdl-q">
        <h3 class="fdl-qname"><span class="fdl-ltr">1080p</span></h3>
        <div>
          <div class="fdl-row">
            <div>
              <div class="fdl-spec"><span class="fdl-ltr">BluRay · x264</span></div>
              <div class="fdl-sub">صدا: فارسی، انگلیسی</div>
            </div>
            <div class="fdl-size">۱٫۵ گیگابایت</div>
            <div class="fdl-acts">
              <a class="fdl-btn fdl-main" href="https://cdn.example.com/movie-dub-1080.mkv" download>دانلود</a>
              <a class="fdl-btn fdl-line" href="https://www.nilfgaard.top/438/?playit=1">پخش آنلاین</a>
            </div>
          </div>
        </div>
      </section>
      <section class="fdl-q">
        <h3 class="fdl-qname"><span class="fdl-ltr">720p</span></h3>
        <div>
          <div class="fdl-row">
            <div>
              <div class="fdl-spec">BluRay · x265 · 10bit</div>
            </div>
            <div class="fdl-size">۸۷۹ مگابایت</div>
            <div class="fdl-acts">
              <a class="fdl-btn fdl-main" href="https://cdn.example.com/movie-dub-720.mkv" download>دانلود</a>
            </div>
          </div>
        </div>
      </section>
    </div>
    <div class="fdl-list" id="fdl-p-sub">
      <section class="fdl-q">
        <h3 class="fdl-qname">480p</h3>
        <div>
          <div class="fdl-row">
            <div>
              <div class="fdl-spec">x264</div>
            </div>
            <div class="fdl-size">۴۶۹ مگابایت</div>
            <div class="fdl-acts">
              <a class="fdl-btn fdl-main" href="https://cdn.example.com/movie-sub-480.mkv" download>دانلود</a>
            </div>
          </div>
        </div>
      </section>
    </div>
  </div>
</section>
''';

      final groups = parseF2MDownloads(html);
      expect(groups, hasLength(1));
      final items = groups.first.items;
      expect(items, hasLength(3));

      expect(items[0].quality, '1080p');
      expect(items[0].title, '1080p');
      expect(items[0].encoder, 'BluRay · x264');
      expect(items[0].size, '1.5 GB');
      expect(items[0].extraTags, containsAll(['Uncut', 'Persian Dubbed']));
      expect(
        items[0].links.single.url,
        'https://cdn.example.com/movie-dub-1080.mkv',
      );
      expect(items[0].links.single.label, 'Download');

      expect(items[1].quality, '720p');
      expect(items[1].size, '879 MB');
      expect(
        items[1].links.single.url,
        'https://cdn.example.com/movie-dub-720.mkv',
      );

      expect(items[2].quality, '480p');
      expect(items[2].size, '469 MB');
      expect(items[2].extraTags, containsAll(['Uncut', 'Soft Subbed']));
      expect(
        items[2].links.single.url,
        'https://cdn.example.com/movie-sub-480.mkv',
      );
    });

    test('parses movie audio-only fdl section', () {
      const html = '''
<section id="downloads">
  <div class="fdl">
    <div class="fdl-top">
      <div class="fdl-tabs">
        <button class="fdl-tab" data-type="more" aria-controls="fdl-p-more">صوت دوبله</button>
      </div>
    </div>
    <div class="fdl-list" id="fdl-p-more">
      <section class="fdl-q">
        <h3 class="fdl-qname">فقط صدا</h3>
        <div>
          <div class="fdl-row">
            <div>
              <div class="fdl-spec">دوبله فارسی</div>
            </div>
            <div class="fdl-size">۱۲۲ مگابایت</div>
            <div class="fdl-acts">
              <a class="fdl-btn fdl-main" href="https://cdn.example.com/audio.mka" download>دانلود</a>
            </div>
          </div>
        </div>
      </section>
    </div>
  </div>
</section>
''';

      final groups = parseF2MDownloads(html);
      expect(groups, hasLength(1));
      final item = groups.first.items.single;
      expect(item.title, 'Audio Only');
      expect(item.quality, isEmpty);
      expect(item.size, '122 MB');
      expect(item.links.single.url, 'https://cdn.example.com/audio.mka');
    });

    test('parses series fdl JSON payload with seasons and episode links', () {
      final payload = {
        'base': {'9': 'https://cdn.example.com/pnot/'},
        'seasons': [
          {
            'types': {
              'sub': [
                {
                  'q': '1080p',
                  'spec': 'x264',
                  'eps': [
                    [1, 1, 0, 1256, 62, 9, 'Series/S01/S01E01.mkv', 1646],
                    [2, 2, 0, 546, 55, 9, 'Series/S01/S01E02.mkv', 1647],
                  ],
                },
                {
                  'q': '720p',
                  'spec': 'x264',
                  'eps': [
                    [1, 1, 0, 546, 62, 9, 'Series/S01/S01E01.720.mkv', 1666],
                  ],
                },
              ],
            },
            'note': {
              'sub': ['به اتمام رسیده', ''],
            },
          },
          {
            'types': {
              'sub': [
                {
                  'q': '1080p',
                  'spec': 'x264',
                  'eps': [
                    [1, 1, 0, 905, 53, 9, 'Series/S02/S02E01.mkv', 1847],
                  ],
                },
              ],
            },
            'note': {
              'sub': ['', ''],
            },
          },
        ],
      };
      final html =
          '''
<section id="downloads">
  <div class="fdl">
    <div class="fdl-seasons">
      <button class="fdl-season" data-season="0">فصل ۱</button>
      <button class="fdl-season" data-season="1">فصل ۲</button>
    </div>
    <div class="fdl-top">
      <div class="fdl-tabs">
        <button class="fdl-tab" data-type="sub" aria-controls="fdl-eps">زیرنویس چسبیده</button>
      </div>
    </div>
    <ul class="fdl-eps" id="fdl-eps"></ul>
    <script type="application/json">${jsonEncode(payload)}</script>
  </div>
</section>
''';

      final groups = parseF2MDownloads(html);
      expect(groups, hasLength(2));

      expect(groups[0].seasonName, 'Season 1 [Completed]');
      expect(groups[0].items, hasLength(2));

      final item1080 = groups[0].items[0];
      expect(item1080.title, '1080p');
      expect(item1080.quality, '1080p');
      expect(item1080.encoder, 'x264');
      expect(item1080.extraTags, ['Soft Subbed']);
      expect(item1080.links, hasLength(2));
      expect(item1080.links[0].label, 'E1 · 1.2 GB');
      expect(
        item1080.links[0].url,
        'https://cdn.example.com/pnot/Series/S01/S01E01.mkv',
      );
      expect(item1080.links[1].label, 'E2 · 546 MB');
      expect(
        item1080.links[1].url,
        'https://cdn.example.com/pnot/Series/S01/S01E02.mkv',
      );

      final item720 = groups[0].items[1];
      expect(item720.quality, '720p');
      expect(item720.size, '546 MB');
      expect(item720.links.single.label, 'E1 · 546 MB');

      expect(groups[1].seasonName, 'Season 2');
      expect(groups[1].items.single.links.single.label, 'E1 · 905 MB');
    });
  });
}

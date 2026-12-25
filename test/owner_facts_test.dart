import 'package:d_watch_lab/models/appraisal.dart';
import 'package:d_watch_lab/services/owner_facts.dart';
import 'package:d_watch_lab/services/prompt.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('legge calibro e referenza dalle note', () {
    String? c(String s) => OwnerFacts.parse(s).caliber;
    String? r(String s) => OwnerFacts.parse(s).reference;
    // Il testo scritto davvero nell'app.
    expect(c('No scatola, quadrante virato.\nCalibro 490\n'), '490');
    expect(c('il calibro è 490.'), '490');
    expect(c('cal. 30L'), '30L');
    expect(c('cal: 7S26'), '7S26');
    expect(r('Ref. 8490-1, calibro 490'), '8490-1');
    expect(r('referenza 8490 1'), '8490 1');
    expect(r('rif 6119-8090'), '6119-8090');
    expect(c('calibro sconosciuto, scala 1'), isNull);
    expect(OwnerFacts.parse('anno 1985, senza scatola').isEmpty, isTrue);
  });

  test('il dato del proprietario vince sulla lettura sbagliata', () {
    final ai = WatchAppraisal.fromJson({
      'brand': 'Longines',
      'model': 'Vintage Manual Wind',
      'caliber': '450',
      'authenticity_note': 'Il calibro 450 è coerente con la marca.',
      'alternatives': [
        {'name': 'Longines 1940 (Rif. 2559)', 'probability': 60}
      ],
      'search_query': 'Longines vintage',
      'must_groups': [
        ['longines']
      ],
    });
    final a = OwnerFacts.parse('Calibro 490').apply(ai);
    expect(a.caliber, '490');
    expect(a.authenticityNote, isEmpty);
    expect(a.alternatives, isEmpty);
    expect(a.searchQuery, 'Longines vintage 490');
    expect(a.mustGroups.last, contains('490'));
    expect(OwnerFacts.parse('niente').apply(ai).caliber, '450');
  });

  test('le alternative inventate non si mostrano', () {
    final a = WatchAppraisal.fromJson({
      'alternatives': [
        {'name': 'Longines 1930 (Rif. 2558 o simile)', 'probability': 30},
        {'name': 'Longines Flagship', 'probability': 20},
      ],
    });
    expect(a.alternatives.single.name, 'Longines Flagship');
  });

  test('nei testi per l\'IA la nota è un dato certo', () {
    expect(buildPrompt(slotLabels: ['Q'], extraInfo: 'Calibro 490'),
        matches(RegExp(r'CERTI[\s\S]*Calibro 490')));
    expect(buildIdentifyPrompt(extraInfo: 'Calibro 490'), contains('CERTI'));
  });
}

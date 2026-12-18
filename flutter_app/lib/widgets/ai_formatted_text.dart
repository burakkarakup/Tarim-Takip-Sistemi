import 'package:flutter/material.dart';
import '../theme/agro_theme.dart';

class AiFormattedText extends StatelessWidget {
  final String metin;

  const AiFormattedText({super.key, required this.metin});

  @override
  Widget build(BuildContext context) {
    final List<String> satirlar = metin.split('\n');
    final List<Widget> ogeler = [];

    for (int i = 0; i < satirlar.length; i++) {
      final String satir = satirlar[i].trimRight();

      if (satir.trim().isEmpty) {
        if (ogeler.isNotEmpty) {
          ogeler.add(const SizedBox(height: 8));
        }
        continue;
      }

      String temizSatir = satir.trimLeft();
      bool baslikMi = false;
      bool maddeMi = false;
      String maddeIsareti = '';

      if (temizSatir.startsWith('### ') ||
          temizSatir.startsWith('## ') ||
          temizSatir.startsWith('# ')) {
        baslikMi = true;
        temizSatir = temizSatir.replaceFirst(RegExp(r'^#{1,3}\s+'), '');
      } else if (temizSatir.startsWith('- ') || temizSatir.startsWith('* ')) {
        maddeMi = true;
        maddeIsareti = '•';
        temizSatir = temizSatir.substring(2).trimLeft();
      } else {
        final numaraEslesme = RegExp(r'^(\d+\.)\s+(.*)$').firstMatch(temizSatir);
        if (numaraEslesme != null) {
          maddeMi = true;
          maddeIsareti = numaraEslesme.group(1)!;
          temizSatir = numaraEslesme.group(2)!;
        }
      }

      final TextStyle temelStil = TextStyle(
        fontSize: baslikMi ? 15.5 : 14.5,
        height: 1.55,
        fontWeight: baslikMi ? FontWeight.w700 : FontWeight.w400,
        color: baslikMi ? AgroColors.forest : AgroColors.textPrimary,
      );

      final List<InlineSpan> parcalar = _kalinParcala(temizSatir, temelStil);

      if (maddeMi) {
        ogeler.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 5),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 22,
                  child: Text(
                    maddeIsareti,
                    style: temelStil.copyWith(
                      fontWeight: FontWeight.w700,
                      color: AgroColors.pine,
                    ),
                  ),
                ),
                Expanded(
                  child: Text.rich(TextSpan(children: parcalar)),
                ),
              ],
            ),
          ),
        );
      } else {
        ogeler.add(
          Padding(
            padding: EdgeInsets.only(
              top: baslikMi && ogeler.isNotEmpty ? 4 : 0,
              bottom: baslikMi ? 4 : 3,
            ),
            child: Text.rich(TextSpan(children: parcalar)),
          ),
        );
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: ogeler,
    );
  }

  List<InlineSpan> _kalinParcala(String metin, TextStyle temelStil) {
    final List<InlineSpan> parcalar = [];
    final RegExp kalinRegex = RegExp(r'\*\*(.+?)\*\*');
    int sonIndex = 0;

    for (final match in kalinRegex.allMatches(metin)) {
      if (match.start > sonIndex) {
        parcalar.add(TextSpan(
          text: metin.substring(sonIndex, match.start),
          style: temelStil,
        ));
      }
      parcalar.add(TextSpan(
        text: match.group(1),
        style: temelStil.copyWith(
          fontWeight: FontWeight.w700,
          color: AgroColors.textPrimary,
        ),
      ));
      sonIndex = match.end;
    }

    if (sonIndex < metin.length) {
      parcalar.add(TextSpan(
        text: metin.substring(sonIndex),
        style: temelStil,
      ));
    }

    return parcalar;
  }
}

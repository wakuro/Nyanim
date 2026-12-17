import 'dart:ui' show Size;

bool isPhoneSize(Size size) =>
    size.width < 600 || (size.height < 500 && size.width < 960);

/// Largeur maximale en points, partagée par la galerie et le choix du visuel.
const galleryPosterWidth = 248.0;

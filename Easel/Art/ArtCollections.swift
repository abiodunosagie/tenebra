import Foundation

// A themed set of searches across the sources. Light and dark pieces of one collection are
// paired together, so a bright Turner by day can become a dark Friedrich by night.
struct ArtCollection: Equatable, Sendable {
  let name: String
  // Artists (or subjects) searched in every source.
  let searches: [String]

  // The owner's taste: old masters, dark pieces, landscapes and quiet interiors.
  static let all: [ArtCollection] = [
    ArtCollection(name: "Romantic Landscapes", searches: [
      "Caspar David Friedrich", "J. M. W. Turner", "Thomas Cole", "Albert Bierstadt", "John Constable",
    ]),
    ArtCollection(name: "Dutch Golden Age", searches: [
      "Rembrandt", "Jacob van Ruisdael", "Aelbert Cuyp", "Aert van der Neer", "Meindert Hobbema",
    ]),
    ArtCollection(name: "Nocturnes", searches: [
      "James McNeill Whistler", "John Atkinson Grimshaw", "Aert van der Neer", "Ivan Aivazovsky",
    ]),
    ArtCollection(name: "Candlelight and Shadow", searches: [
      "Caravaggio", "Georges de La Tour", "Joseph Wright of Derby", "Jusepe de Ribera",
    ]),
    ArtCollection(name: "Quiet Interiors", searches: [
      "Vilhelm Hammershøi", "Pieter de Hooch", "Johannes Vermeer",
    ]),
    ArtCollection(name: "The Sea", searches: [
      "Ivan Aivazovsky", "Winslow Homer", "Ludolf Backhuysen", "Willem van de Velde",
    ]),
  ]
}

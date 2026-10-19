import Foundation

// A themed set of searches across the sources. In a pairs collection, light and dark pieces
// are paired, so a bright Turner by day can become a dark Friedrich by night. A portraits
// collection takes dark portraits and hangs each one whole on its own wall (PortraitComposer),
// one picture for both light and dark mode, like the owner's Rembrandt.
struct ArtCollection: Equatable, Sendable {
  enum Kind: Equatable, Sendable { case pairs, portraits }

  let name: String
  // Artists (or subjects) searched in every source.
  let searches: [String]
  var kind: Kind = .pairs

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
    ArtCollection(name: "Old Master Portraits", searches: [
      "Rembrandt self-portrait", "Rembrandt portrait", "Caravaggio", "Titian portrait", "Diego Velázquez",
      "Frans Hals", "Anthony van Dyck", "Hans Holbein", "Albrecht Dürer", "Jusepe de Ribera",
      "Francisco de Zurbarán", "El Greco", "Peter Paul Rubens portrait", "Georges de La Tour",
    ], kind: .portraits),
    ArtCollection(name: "The Sea", searches: [
      "Ivan Aivazovsky", "Winslow Homer", "Ludolf Backhuysen", "Willem van de Velde",
    ]),
  ]
}

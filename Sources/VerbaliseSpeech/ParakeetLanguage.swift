import FluidAudio

// FluidAudio's `Language` collides with VerbaliseCore's, and the module also
// declares a type named `FluidAudio`, so neither name can be qualified from a
// file that imports both. This file imports FluidAudio alone to name it.
typealias ParakeetLanguage = Language

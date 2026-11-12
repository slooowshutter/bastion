//! Card E19. The city list and the name of a new workspace
//! (CONTRACTS-2.md section 6.2). No disk, no git: the caller says which
//! names are taken.

// The stubs do not use their arguments. Card E19 removes this line.
#![allow(unused_variables)]
use pitwall_core::not_built;

/// The cities of `cities.txt`, in the order of the file: `CITY_COUNT` lines.
pub fn cities() -> Vec<&'static str> {
    not_built("E19")
}

/// Picks the name of a new workspace.
///
/// `roll(n)` gives a number from 0 to n - 1, each with the same chance.
/// `taken(name)` says if the project used the name before or a branch with
/// it exists. The function calls `roll(CITY_COUNT)` for a city and tries the
/// city, then the city with `-2`, `-3`, up to `-<NAME_SUFFIX_MAX>`, and returns the
/// first one that is not taken. When all of them are taken it rolls again, for at
/// most `NAME_TRIES` cities. `None` after that.
pub fn pick_name(roll: &mut dyn FnMut(usize) -> usize, taken: &dyn Fn(&str) -> bool) -> Option<String> {
    not_built("E19")
}

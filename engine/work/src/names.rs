//! Card E19. The city list and the name of a new workspace
//! (CONTRACTS-2.md section 6.2). No disk, no git: the caller says which
//! names are taken.

use pitwall_core::limits::{CITY_COUNT, NAME_SUFFIX_MAX, NAME_TRIES};

/// The cities of `cities.txt`, in the order of the file: `CITY_COUNT` lines.
pub fn cities() -> Vec<&'static str> {
    include_str!("cities.txt").lines().collect()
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
    let list = cities();
    for _ in 0..NAME_TRIES {
        let Some(&city) = list.get(roll(CITY_COUNT)) else {
            continue;
        };
        if !taken(city) {
            return Some(city.to_string());
        }
        for suffix in 2..=NAME_SUFFIX_MAX {
            let candidate = format!("{city}-{suffix}");
            if !taken(&candidate) {
                return Some(candidate);
            }
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use std::cell::RefCell;

    use super::{cities, pick_name};
    use pitwall_core::limits::{CITY_COUNT, NAME_SUFFIX_MAX, NAME_TRIES};

    #[test]
    fn e19_the_suffixes_stay_between_two_and_the_max() {
        let list = cities();
        let city = list[0];
        let asked = RefCell::new(Vec::new());
        let mut roll = |_| 0;
        let name = pick_name(&mut roll, &|name| {
            asked.borrow_mut().push(name.to_string());
            true
        });
        assert_eq!(name, None);
        for asked in asked.borrow().iter() {
            if asked == city {
                continue;
            }
            let rest = asked
                .strip_prefix(&format!("{city}-"))
                .unwrap_or_else(|| panic!("{asked:?} is not a name of {city}"));
            let number: u32 = rest.parse().unwrap_or_else(|_| panic!("{asked:?} has no number"));
            assert!(
                (2..=NAME_SUFFIX_MAX).contains(&number),
                "{asked:?} has a number outside 2 to {NAME_SUFFIX_MAX}"
            );
        }
    }

    #[test]
    fn e19_the_same_city_fifty_times_gives_none() {
        let rolls = RefCell::new(0usize);
        let mut roll = |_| {
            *rolls.borrow_mut() += 1;
            0
        };
        assert_eq!(pick_name(&mut roll, &|_| true), None);
        assert_eq!(*rolls.borrow(), NAME_TRIES);
        assert_eq!(cities().len(), CITY_COUNT);
    }
}

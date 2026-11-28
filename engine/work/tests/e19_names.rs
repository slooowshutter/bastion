//! Acceptance tests of card E19: the city list and the name picker.
//! CONTRACTS-2.md section 6.2.

use std::cell::RefCell;
use std::collections::BTreeSet;

use bastion_core::limits::{CITY_COUNT, NAME_TRIES};
use bastion_work::names::{cities, pick_name};

#[test]
fn e19_the_list_has_the_form_of_the_contract() {
    let list = cities();
    assert_eq!(list.len(), CITY_COUNT);
    for city in &list {
        assert!((3..=16).contains(&city.len()), "{city:?} has a wrong length");
        assert!(
            city.bytes().all(|b| b.is_ascii_lowercase() || b == b'-'),
            "{city:?} has a character outside a to z and -"
        );
        assert!(!city.starts_with('-') && !city.ends_with('-') && !city.contains("--"), "{city:?}");
        // A city never looks like a numbered name: no digit, so "-2" cannot be part of it.
    }
    let mut sorted = list.clone();
    sorted.sort_unstable();
    assert_eq!(list, sorted, "the list is in the order of the alphabet");
    assert_eq!(list.iter().collect::<BTreeSet<_>>().len(), CITY_COUNT, "a city is there twice");
    for known in ["caracas", "lisbon", "nairobi"] {
        assert!(list.contains(&known), "{known} is a city of the list");
    }
}

#[test]
fn e19_the_roll_picks_the_city() {
    let list = cities();
    for index in [0, 17, CITY_COUNT - 1] {
        let sides = RefCell::new(Vec::new());
        let mut roll = |n: usize| {
            sides.borrow_mut().push(n);
            index
        };
        assert_eq!(pick_name(&mut roll, &|_| false).as_deref(), Some(list[index]));
        assert_eq!(*sides.borrow(), [CITY_COUNT], "one roll, over the whole list");
    }
}

#[test]
fn e19_a_taken_name_gets_the_next_number() {
    let list = cities();
    let city = list[5];
    let taken: BTreeSet<String> = [city.to_string(), format!("{city}-2"), format!("{city}-3")].into();
    let mut roll = |_| 5;
    assert_eq!(pick_name(&mut roll, &|name| taken.contains(name)), Some(format!("{city}-4")));
    // "-1" is never a name.
    let asked = RefCell::new(Vec::new());
    let mut roll = |_| 5;
    pick_name(&mut roll, &|name| {
        asked.borrow_mut().push(name.to_string());
        name == city
    });
    assert_eq!(*asked.borrow(), [city.to_string(), format!("{city}-2")]);
}

#[test]
fn e19_a_city_with_99_names_taken_gives_way_to_another() {
    let list = cities();
    let rolls = RefCell::new(0usize);
    let mut roll = |_| {
        *rolls.borrow_mut() += 1;
        if *rolls.borrow() == 1 { 3 } else { 4 }
    };
    let full = list[3];
    let name = pick_name(&mut roll, &|name| {
        name == full || name.strip_prefix(full).is_some_and(|rest| rest.starts_with('-'))
    });
    assert_eq!(name.as_deref(), Some(list[4]));
    assert_eq!(*rolls.borrow(), 2);
}

#[test]
fn e19_when_everything_is_taken_the_answer_is_none_after_the_tries() {
    let rolls = RefCell::new(0usize);
    let mut roll = |n: usize| {
        *rolls.borrow_mut() += 1;
        *rolls.borrow() % n
    };
    assert_eq!(pick_name(&mut roll, &|_| true), None);
    assert_eq!(*rolls.borrow(), NAME_TRIES);
}

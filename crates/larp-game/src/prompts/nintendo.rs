//! Switch Pro and paired Joy-Con labels for the title's positional Xbox controls. Only the
//! pictures change: SDL keeps supplying the same south/east/west/north input.

use larp_core::pad::PadControl;

use super::playstation::{Redraw, redraw_as};
use super::{Glyph, Refusal};

fn redraw(controls: &'static [PadControl]) -> Option<Redraw> {
    use PadControl as C;
    Some(match controls {
        [C::A] => Redraw::FaceLabel("B"), // south
        [C::B] => Redraw::FaceLabel("A"), // east
        [C::X] => Redraw::FaceLabel("Y"), // west
        [C::Y] => Redraw::FaceLabel("X"), // north
        [C::LeftShoulder] => Redraw::Bumper("L"),
        [C::RightShoulder] => Redraw::Bumper("R"),
        [C::LeftTrigger] => Redraw::Trigger("ZL"),
        [C::RightTrigger] => Redraw::Trigger("ZR"),
        [C::Menu] => Redraw::Button("+"),
        [C::View] => Redraw::Button("-"),
        _ => return None,
    })
}

pub(super) fn nintendo(
    movie: &[u8],
    glyph: &dyn Fn(char) -> Option<Glyph>,
) -> Result<Vec<u8>, Refusal> {
    redraw_as(movie, glyph, "BAYXLRZ+-", "Nintendo", redraw)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::prompts::playstation::tests::title_like;
    use larp_formats::gfx::{Contour, Edge, Movie};

    // Each glyph has a distinct aspect ratio. Uniform scaling preserves it,
    // so bounds read from the serialized movie identify the actual label.
    fn width(c: char) -> f64 {
        0.3 + "ABXYLRZ+-".find(c).unwrap() as f64 * 0.1
    }

    fn glyph(c: char) -> Option<Glyph> {
        let w = width(c);
        Some(Glyph {
            contours: vec![Contour {
                start: [0.0, 0.0],
                edges: [[w, 0.0], [w, 1.0], [0.0, 1.0], [0.0, 0.0]]
                    .map(Edge::Line)
                    .to_vec(),
            }],
            advance_ems: w + 0.1,
        })
    }

    fn assert_letter(movie: &Movie, id: u16, letter: char) {
        let shape = movie.shape_look(id).unwrap();
        let ratio = f64::from(shape.high.x - shape.low.x) / f64::from(shape.high.y - shape.low.y);
        assert!(
            (ratio - width(letter)).abs() < 0.01,
            "shape {id}: expected {letter}, got ratio {ratio}"
        );
    }

    #[test]
    fn the_movie_draws_physical_switch_labels_in_the_titles_control_slots() {
        let own = title_like();
        let drawn = nintendo(&own, &glyph).unwrap();
        let movie = Movie::parse(&drawn).unwrap();
        // Fixture icon n has its front lettering at shape 100*n + 2.
        for (icon, label) in [
            (30, 'B'),
            (31, 'A'),
            (32, 'Y'),
            (33, 'X'),
            (34, 'L'),
            (36, 'R'),
            (38, '+'),
            (39, '-'),
        ] {
            assert_letter(&movie, 100 * icon + 2, label);
        }
        // Each trigger's two letters are distinct shapes, Z first.
        for (icon, last) in [(35, 'L'), (37, 'R')] {
            assert_letter(&movie, 100 * icon + 1, 'Z');
            assert_letter(&movie, 100 * icon + 2, last);
        }
        // Sticks and directional prompts retain the original geometry.
        let original = Movie::parse(&own).unwrap();
        for icon in [4, 8, 12, 16, 17, 25, 26, 58, 59] {
            for part in 0..3 {
                let id = 100 * icon + part;
                assert_eq!(movie.shape_look(id), original.shape_look(id), "shape {id}");
            }
        }
    }

    #[test]
    fn an_unavailable_letter_leaves_that_button_intact() {
        let own = title_like();
        let drawn = nintendo(&own, &|c| if c == 'B' { None } else { glyph(c) }).unwrap();
        let original = Movie::parse(&own).unwrap();
        let movie = Movie::parse(&drawn).unwrap();
        assert_eq!(movie.shape_look(3002), original.shape_look(3002));
        assert_ne!(movie.shape_look(3102), original.shape_look(3102));
    }
}

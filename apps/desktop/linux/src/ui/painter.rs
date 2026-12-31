//! A widget that draws itself with a function.

use gtk::prelude::*;
use gtk::subclass::prelude::*;
use gtk::{glib, graphene};
use std::cell::RefCell;
use std::rc::Rc;

type Draw = Rc<dyn Fn(&Painter, &gtk::Snapshot)>;

mod imp {
    use super::*;

    #[derive(Default)]
    pub struct Painter {
        pub draw: RefCell<Option<Draw>>,
    }

    #[glib::object_subclass]
    impl ObjectSubclass for Painter {
        const NAME: &'static str = "OpenshotPainter";
        type Type = super::Painter;
        type ParentType = gtk::Widget;
    }

    impl ObjectImpl for Painter {}

    impl WidgetImpl for Painter {
        fn snapshot(&self, snapshot: &gtk::Snapshot) {
            let draw = self.draw.borrow().clone();
            if let Some(draw) = draw {
                draw(&self.obj(), snapshot);
            }
        }
    }
}

glib::wrapper! {
    pub struct Painter(ObjectSubclass<imp::Painter>) @extends gtk::Widget, @implements gtk::Buildable, gtk::ConstraintTarget;
}

impl Painter {
    pub fn new(draw: impl Fn(&Painter, &gtk::Snapshot) + 'static) -> Painter {
        let painter: Painter = glib::Object::new();
        painter.set_draw(draw);
        painter
    }

    pub fn set_draw(&self, draw: impl Fn(&Painter, &gtk::Snapshot) + 'static) {
        self.imp().draw.replace(Some(Rc::new(draw)));
        self.queue_draw();
    }

    pub fn whole(&self) -> graphene::Rect {
        graphene::Rect::new(0.0, 0.0, self.width() as f32, self.height() as f32)
    }
}

pub fn rect(x: f64, y: f64, w: f64, h: f64) -> graphene::Rect {
    graphene::Rect::new(x as f32, y as f32, w as f32, h as f32)
}

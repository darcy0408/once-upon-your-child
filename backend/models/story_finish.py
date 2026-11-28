from ..database import db


class StoryFinish(db.Model):
    """One row per story a child has read to the end.

    The count of rows for a child is what earns new things in the app. A story
    read twice is one row, so the count cannot be run up by re-opening the
    same story. ``child_profile_id`` is the device-made profile id, or "" when
    the family has not set up profiles; ``story_key`` is the story's id.
    Neither is a name or anything a child typed.
    """

    __tablename__ = "story_finish"

    id = db.Column(db.Integer, primary_key=True)
    user_id = db.Column(
        db.String(36), db.ForeignKey("user.id"), nullable=False, index=True
    )
    child_profile_id = db.Column(db.String(64), nullable=False, default="")
    story_key = db.Column(db.String(64), nullable=False)
    finished_at = db.Column(db.DateTime, default=db.func.now(), nullable=False)

    __table_args__ = (
        db.UniqueConstraint(
            "user_id",
            "child_profile_id",
            "story_key",
            name="uq_story_finish_user_profile_story",
        ),
    )

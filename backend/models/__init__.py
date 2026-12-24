# Import all models to ensure they are registered with SQLAlchemy
from .achievement import AchievementStats, UserAchievement
from .analytics_event import AnalyticsEvent
from .audit_log import AuditLog
from .character import Character
from .consent_record import ConsentRecord, ConsentVerificationCode
from .gift_code import GiftCode
from .illustration_cache import IllustrationCache
from .interactive_story import (
    InteractiveStory,
    InventoryItem,
    StoryChoice,
    StorySegment,
    StoryState,
)
from .parent_hidden_context import ParentHiddenContext
from .story import Story
from .story_finish import StoryFinish
from .stripe_event import StripeSubscriptionCursor, StripeWebhookEvent
from .tts_audio_cache import TtsAudioCache
from .user import User

__all__ = [
    "AchievementStats",
    "UserAchievement",
    "AnalyticsEvent",
    "AuditLog",
    "Character",
    "ConsentRecord",
    "ConsentVerificationCode",
    "GiftCode",
    "IllustrationCache",
    "InteractiveStory",
    "InventoryItem",
    "StoryChoice",
    "StorySegment",
    "StoryState",
    "ParentHiddenContext",
    "Story",
    "StoryFinish",
    "StripeSubscriptionCursor",
    "StripeWebhookEvent",
    "TtsAudioCache",
    "User",
]

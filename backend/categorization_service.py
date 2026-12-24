"""Expense-only classification using the saved TF-IDF and logistic model."""

from pathlib import Path

import joblib


CONFIDENCE_THRESHOLD = 0.40
ML_CATEGORIES = frozenset({"Food", "Travel", "Shopping", "Bills", "Health", "Entertainment"})
ARTIFACT_DIRECTORY = Path(__file__).resolve().parent / "ml_models"


class CategorizationError(Exception):
    def __init__(self, code, message, http_status):
        super().__init__(message)
        self.code = code
        self.message = message
        self.http_status = http_status

    def response(self):
        return {"status": "error", "code": self.code, "message": self.message}


class ArtifactLoadError(RuntimeError):
    """The saved classifier and vectorizer cannot be used."""


class CategorizationService:
    def __init__(self, *, model=None, vectorizer=None):
        if (model is None) != (vectorizer is None):
            raise ValueError("Provide both model and vectorizer, or neither.")
        if model is None:
            try:
                model = joblib.load(ARTIFACT_DIRECTORY / "expense_categorization_model.joblib")
                vectorizer = joblib.load(ARTIFACT_DIRECTORY / "expense_categorization_vectorizer.joblib")
            except Exception as error:
                raise ArtifactLoadError("Expense categorization artifacts could not be loaded.") from error
        try:
            classes = tuple(str(label) for label in model.classes_)
            if len(classes) != 6 or set(classes) != ML_CATEGORIES:
                raise ValueError("Unexpected classifier classes")
            if not callable(model.predict_proba) or not callable(vectorizer.transform):
                raise ValueError("Incompatible classifier or vectorizer")
            if model.n_features_in_ != len(vectorizer.vocabulary_):
                raise ValueError("Classifier and vectorizer feature counts differ")
        except Exception as error:
            raise ArtifactLoadError("Expense categorization artifacts are incompatible.") from error
        self.model = model
        self.vectorizer = vectorizer
        self.classes = classes
        self._test_feature_index = vectorizer.vocabulary_.get("test")

    def categorize(self, description):
        if not isinstance(description, str) or not description.strip():
            raise CategorizationError("INVALID_DESCRIPTION", "A non-empty string description is required.", 400)
        if len(description) > 1000:
            raise CategorizationError("INVALID_DESCRIPTION", "Description must be 1000 characters or fewer.", 400)
        try:
            features = self.vectorizer.transform([description.strip()])
            probabilities = self.model.predict_proba(features)[0]
            if len(probabilities) != len(self.classes):
                raise ValueError("Unexpected probability count")
            index = max(range(len(probabilities)), key=lambda i: probabilities[i])
            confidence = float(probabilities[index])
            if not 0.0 <= confidence <= 1.0:
                raise ValueError("Invalid probability")
            predicted = self.classes[index]
        except Exception as error:
            raise CategorizationError("CATEGORIZATION_FAILED", "Unable to categorize this expense right now.", 500) from error
        category = predicted if confidence >= CONFIDENCE_THRESHOLD else "Other"
        if predicted == "Health" and self._has_only_test_feature(features):
            category = "Other"

        return {
            "predicted_category": predicted,
            "category": category,
            "confidence": confidence,
        }

    def _has_only_test_feature(self, features):
        """Reject Health when `test` is the only recognized TF-IDF signal."""
        if self._test_feature_index is None:
            return False
        try:
            active_indices = features.getrow(0).indices
        except Exception:
            return False
        return (
            len(active_indices) == 1
            and int(active_indices[0]) == self._test_feature_index
        )

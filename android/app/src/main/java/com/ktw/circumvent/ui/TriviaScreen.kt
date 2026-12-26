package com.ktw.circumvent.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Cancel
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ktw.circumvent.data.GameException.Reason
import com.ktw.circumvent.model.ChatGame
import com.ktw.circumvent.model.LetterMark
import com.ktw.circumvent.model.Trivia

/** A game of Trivia, opened from its card. */
@Composable
internal fun TriviaScreen(
    play: TriviaPlay,
    uid: String,
    name: (String) -> String?,
    /** The starter deleted the card, which closes the game for everyone. */
    isCardDeleted: Boolean,
    playAgain: PlayAgain?,
    onClose: () -> Unit,
) {
    val followed by play.followed.collectAsStateWithLifecycle()
    var asksToLeave by remember { mutableStateOf(false) }
    val losesAnswers = play.session.hasUnsentAnswers && !isCardDeleted
    val leave = { if (losesAnswers) asksToLeave = true else onClose() }
    BackHandler(onBack = leave)
    TriviaPage(
        title = play.kind.title,
        content = if (isCardDeleted) {
            TriviaContent.Message(Reason.DELETED.text)
        } else {
            TriviaContent.of(play.session, followed, uid, name)
        },
        onClose = leave,
        onPlay = play::play,
        onChoose = play::choose,
        onNext = play::next,
        onRetry = play::retry,
        playAgain = playAgain,
    )
    // Gone when there is nothing left to lose, such as after the game was deleted.
    if (asksToLeave && losesAnswers) {
        AlertDialog(
            onDismissRequest = { asksToLeave = false },
            title = { Text("Leave this game?") },
            text = { Text("Your answers won't be saved. You can play again from the first question.") },
            confirmButton = {
                TextButton(onClick = onClose) { Text("Leave", color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { asksToLeave = false }) { Text("Keep Playing") } },
        )
    }
}

/** Every state of the game's screen, from plain values. */
@Composable
internal fun TriviaPage(
    title: String,
    content: TriviaContent,
    onClose: () -> Unit = {},
    onPlay: () -> Unit = {},
    onChoose: (Int) -> Unit = {},
    onNext: () -> Unit = {},
    onRetry: () -> Unit = {},
    playAgain: PlayAgain? = null,
) = GameScaffold(title, onClose) {
    when (content) {
        TriviaContent.Loading -> LoadingMessage("Loading…")
        is TriviaContent.Message -> CenteredMessage(content.text, "")
        is TriviaContent.Ready -> ReadyPage(content, onPlay)
        // Each question starts at the top.
        is TriviaContent.Question -> key(content.number) { QuestionPage(content, onChoose, onNext) }
        TriviaContent.Sending -> LoadingMessage("Sending your answers…")
        is TriviaContent.SendFailed -> LoadFailedMessage("Your answers weren't sent", content.why, onRetry)
        is TriviaContent.Results -> ResultsPage(content, playAgain)
    }
}

@Composable
private fun PageButton(text: String, isEnabled: Boolean, onClick: () -> Unit) =
    Button(onClick, Modifier.fillMaxWidth().heightIn(min = 52.dp), enabled = isEnabled) { Text(text) }

@Composable
private fun ReadyPage(ready: TriviaContent.Ready, onPlay: () -> Unit) = GamePage(
    footer = if (ready.canPlay) {
        { PageButton(if (ready.isJoining) "Getting Questions…" else GameCardState.PLAY, !ready.isJoining, onPlay) }
    } else {
        null
    },
) {
    Text(ready.played, style = MaterialTheme.typography.headlineSmall, modifier = Modifier.semantics { heading() })
    if (ready.canPlay) {
        Text(
            "Up to ${ChatGame.MAX_PLAYERS} people answer the same ${Trivia.QUESTIONS_PER_GAME} questions. " +
                "Take your time: there's no timer, and the game stays open for a day.",
        )
        Text("You see everyone's scores once you have played.")
    } else {
        Text("This game is full. You can see the results when it ends.")
    }
    ready.problem?.let {
        Text(
            it,
            color = MaterialTheme.colorScheme.error,
            modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
        )
    }
}

@Composable
private fun QuestionPage(question: TriviaContent.Question, onChoose: (Int) -> Unit, onNext: () -> Unit) = GamePage(
    footer = {
        PageButton(if (question.number == question.total) "Send Answers" else "Next", question.choice != null, onNext)
    },
) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(
            "Question ${question.number} of ${question.total}",
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        LinearProgressIndicator(
            progress = { question.number.toFloat() / question.total },
            modifier = Modifier.fillMaxWidth().clearAndSetSemantics {},
        )
    }
    Text(
        question.question.text,
        style = MaterialTheme.typography.headlineSmall,
        // TalkBack reads the next question by itself.
        modifier = Modifier.semantics {
            heading()
            liveRegion = LiveRegionMode.Polite
        },
    )
    Column(Modifier.selectableGroup(), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        question.question.choices.forEachIndexed { index, choice ->
            Choice(choice, isChosen = question.choice == index) { onChoose(index) }
        }
    }
}

private val PanelShape = RoundedCornerShape(14.dp)

@Composable
private fun Choice(text: String, isChosen: Boolean, onClick: () -> Unit) = Surface(
    shape = PanelShape,
    color = MaterialTheme.colorScheme.surfaceContainer,
    border = BorderStroke(2.dp, if (isChosen) MaterialTheme.colorScheme.primary else Color.Transparent),
) {
    Row(
        Modifier
            .fillMaxWidth()
            .heightIn(min = 56.dp)
            .selectable(isChosen, role = Role.RadioButton, onClick = onClick)
            .padding(14.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        RadioButton(isChosen, onClick = null)
        Text(text, Modifier.weight(1f))
    }
}

@Composable
private fun ResultsPage(results: TriviaContent.Results, playAgain: PlayAgain?) = GamePage(playAgainFooter(playAgain)) {
    results.notice?.let { Text(it) }
    val large = MaterialTheme.typography.headlineSmall
    results.own?.let { Text(it, style = large, modifier = Modifier.semantics { heading() }) }
    Text(results.status, style = if (results.own == null) large else MaterialTheme.typography.bodyLarge)
    if (results.scores.isNotEmpty()) {
        SectionTitle("Scores")
        Panel { PlayerScoreList(results.scores, MaterialTheme.colorScheme.onSurface) }
    }
    SectionTitle("Answers")
    results.answers.forEachIndexed { index, answer -> AnswerPanel(index + 1, answer) }
}

@Composable
private fun SectionTitle(text: String) =
    Text(text, style = MaterialTheme.typography.titleMedium, modifier = Modifier.semantics { heading() })

@Composable
private fun Panel(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) = Column(
    modifier
        .fillMaxWidth()
        .background(MaterialTheme.colorScheme.surfaceContainer, PanelShape)
        .padding(14.dp),
    verticalArrangement = Arrangement.spacedBy(6.dp),
    content = content,
)

@Composable
private fun AnswerPanel(number: Int, answer: TriviaContent.Answer) = Panel(Modifier.semantics(mergeDescendants = true) {}) {
    Text("$number. ${answer.question}")
    MarkedChoice(
        Icons.Filled.CheckCircle,
        LetterMark.CORRECT.colors.fill,
        answer.rightChoice,
        spoken = "${if (answer.isRight == true) "You were right" else "Right answer"}: ${answer.rightChoice}",
        weight = FontWeight.SemiBold,
    )
    answer.ownChoice?.let { MarkedChoice(Icons.Filled.Cancel, MaterialTheme.colorScheme.error, "You chose $it") }
}

@Composable
private fun MarkedChoice(
    icon: ImageVector,
    tint: Color,
    text: String,
    spoken: String = text,
    weight: FontWeight = FontWeight.Normal,
) = Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
    Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(22.dp))
    Text(text, Modifier.weight(1f).semantics { contentDescription = spoken }, fontWeight = weight)
}

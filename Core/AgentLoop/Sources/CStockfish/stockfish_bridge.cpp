// Added for YQcontrol (2026). Part of a work based on Stockfish 11, under the GPLv3 (see COPYING.txt).

#include "include/stockfish_bridge.h"

#include <cstring>
#include <deque>
#include <iostream>
#include <mutex>
#include <sstream>
#include <string>

#include "bitboard.h"
#include "endgame.h"
#include "movegen.h"
#include "position.h"
#include "search.h"
#include "thread.h"
#include "timeman.h"
#include "tt.h"
#include "uci.h"

namespace PSQT { void init(); }

namespace {

  // Stockfish reports what it thinks on std::cout. Nobody reads that here.
  struct Quiet : std::streambuf {
    int overflow(int c) override { return c == traits_type::eof() ? 0 : c; }
    std::streamsize xsputn(const char*, std::streamsize n) override { return n; }
  };

  void start() {
    static std::once_flag once;
    std::call_once(once, [] {
      static Quiet quiet;
      std::cout.rdbuf(&quiet);
      UCI::init(Options);
      PSQT::init();
      Bitboards::init();
      Position::init();
      Bitbases::init();
      Endgames::init();
      Threads.set(1);
      Search::clear();
    });
  }

  int give(const std::string& text, char* out, int length) {
    if (!out || length <= 0 || text.size() >= size_t(length)) return 1;
    std::memcpy(out, text.c_str(), text.size() + 1);
    return 0;
  }

  bool set(Position& pos, StateListPtr& states, const char* fen) {
    if (!fen || !*fen) return false;
    states = StateListPtr(new std::deque<StateInfo>(1));
    pos.set(fen, false, &states->back(), Threads.main());
    return pos.pos_is_ok();
  }
}

int yq_chess_legal(const char *fen, char *out, int length) {
  start();
  Position pos; StateListPtr states;
  if (!set(pos, states, fen)) return 1;
  std::string all;
  for (const auto& m : MoveList<LEGAL>(pos)) all += (all.empty() ? "" : " ") + UCI::move(m, false);
  return give(all, out, length);
}

int yq_chess_after(const char *fen, const char *move, char *out, int length) {
  start();
  Position pos; StateListPtr states;
  if (!move || !set(pos, states, fen)) return 1;
  std::string text(move);
  Move m = UCI::to_move(pos, text);
  if (m == MOVE_NONE) return 2;
  states->emplace_back();
  pos.do_move(m, states->back());
  return give(pos.fen(), out, length);
}

int yq_chess_in_check(const char *fen) {
  start();
  Position pos; StateListPtr states;
  if (!set(pos, states, fen)) return -1;
  return pos.checkers() ? 1 : 0;
}

int yq_chess_best(const char *fen, const char *moves, int milliseconds, int skill, char *out, int length) {
  start();
  Position pos; StateListPtr states;
  if (!set(pos, states, fen)) return 1;
  std::istringstream played(moves ? moves : "");
  std::string token;
  while (played >> token) {
    Move m = UCI::to_move(pos, token);
    if (m == MOVE_NONE) return 2;
    states->emplace_back();
    pos.do_move(m, states->back());
  }
  if (!MoveList<LEGAL>(pos).size()) return 3;
  Options["Skill Level"] = std::to_string(skill < 0 ? 0 : skill > 20 ? 20 : skill);
  Search::LimitsType limits;
  limits.startTime = now();
  limits.movetime = milliseconds < 10 ? 10 : milliseconds;
  Threads.start_thinking(pos, states, limits, false);
  Threads.main()->wait_for_search_finished();
  // As in Search: with a lower skill the chosen move is swapped to the front.
  const auto& roots = Threads.main()->rootMoves;
  if (roots.empty() || roots[0].pv.empty()) return 4;
  return give(UCI::move(roots[0].pv[0], false), out, length);
}

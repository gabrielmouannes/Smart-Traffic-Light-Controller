

            XDEF  Entry, _Startup
            ABSENTRY Entry

            INCLUDE 'derivative.inc'

ROMStart    EQU   $4000



;==============================================================================
;                              CONSTANTS
;==============================================================================

ROADA       EQU   0                 ; value of ACTIVE when road A is served
ROADB       EQU   1                 ; value of ACTIVE when road B is served

PH_GREEN    EQU   0                 ; phase codes stored in PHASE
PH_YELLOW   EQU   1
PH_RED      EQU   2

YELLOW_T    EQU   3                 ; yellow duration (s)
RED_T       EQU   2                 ; all-red duration (s)
EMERG_T     EQU   8                 ; emergency green duration (s)
HEAVY_LVL   EQU   230               ; bonus : heavy traffic threshold

;------------------------------- PORTA patterns -------------------------------
;                                  PA5 PA4 PA3 PA2 PA1 PA0
;                                  BR  BY  BG  AR  AY  AG
A_GRN_B_RED EQU   %00100001         ; A green  , B red
A_YEL_B_RED EQU   %00100010         ; A yellow , B red
B_GRN_A_RED EQU   %00001100         ; B green  , A red
B_YEL_A_RED EQU   %00010100         ; B yellow , A red
ALL_RED     EQU   %00100100         ; A red    , B red

;------------------------------- PWME bits ------------------------------------
PWM4_BIT    EQU   %00010000         ; channel 4 -> 1 kHz tone
PWM5_BIT    EQU   %00100000         ; channel 5 -> 5 kHz tone



;==============================================================================
;                           DATA DEFINITION (RAM)
;==============================================================================

            ORG   RAMStart

DENSA       DC.B  0                 ; ATD value of road A (0..255)
DENSB       DC.B  0                 ; ATD value of road B (0..255)
TGREEN      DC.B  0                 ; green duration of the served road (s)

TIMELEFT    DC.B  0                 ; seconds left in current phase
HALFSEC     DC.B  2                 ; counts 2 x 0.5 s = 1 s
TICK        DC.B  0                 ; set to 1 by the ISR every second

ACTIVE      DC.B  ROADA             ; road currently served (A / B)
PHASE       DC.B  PH_RED            ; green / yellow / red

LASTROAD    DC.B  $FF               ; last road that got green ($FF = none)
STREAK      DC.B  0                 ; successive greens of LASTROAD (max 2)

EMERG       DC.B  0                 ; 1 = emergency requested (IRQ)
IRQLOCK     DC.B  0                 ; debounce lock for PB1
PEDREQ      DC.B  0                 ; 1 = pedestrian request pending
HEAVY       DC.B  0                 ; 1 = heavy traffic (bonus)

STATEA      DC.B  'R'               ; character shown on LCD for road A
STATEB      DC.B  'R'               ; character shown on LCD for road B

CHARCNT     DC.B  0                 ; character counter (LCD strings)
DCOUNT      DC.B  0                 ; counter of the 8 s software delay



;==============================================================================
;                              CODE SECTION
;==============================================================================

;==============================================================================
;  PART 1 : SETUP , MAIN CYCLE , ROAD DECISION
;==============================================================================

            ORG   ROMStart


Entry:
_Startup:

            LDS   #RAMEnd+1         ; initialize the stack pointer



;------------------------------------------------------------------------------
;  1) PORT CONFIGURATION
;------------------------------------------------------------------------------

            MOVB  #%00111111, DDRA  ; PA5..PA0 outputs -> 6 traffic LEDs
            CLR   PORTA             ; all traffic LEDs OFF

            MOVB  #$F0, DDRB        ; PB7..PB4 = LEDs , PB3..PB0 = DIP inputs
            MOVB  #$F0, PORTB       ; board LEDs OFF (active low)
            MOVB  #$02, PUCR        ; pull-ups on PORTB inputs (DIP switches)



;------------------------------------------------------------------------------
;  2) SPI0 CONFIGURATION  (LCD through 74HC595)
;------------------------------------------------------------------------------

            MOVB  #$10, MODRR       ; route SPI0 to Port M (PM2..PM5)
            MOVB  #$38, DDRM        ; PM3 (SS), PM4 (MOSI), PM5 (SCK) outputs
            MOVB  #$52, SPI0CR1     ; SPI enable, master, SS output, MSB first
            MOVB  #$10, SPI0CR2     ; MODFEN = 1 -> SS controlled automatically
            MOVB  #$00, SPI0BR      ; baud rate = bus / 2



;------------------------------------------------------------------------------
;  3) ATD0 CONFIGURATION
;     ATD0CTL5 is written later, each time a channel is read
;------------------------------------------------------------------------------

            MOVB  #$80, ATD0CTL2    ; ADPU = 1 -> ATD powered up
            MOVB  #$08, ATD0CTL3    ; 1 conversion per sequence
            MOVB  #$80, ATD0CTL4    ; 8-bit resolution



;------------------------------------------------------------------------------
;  4) PWM CONFIGURATION
;------------------------------------------------------------------------------

            CLR   PWME              ; both channels OFF until needed

            MOVB  #%00110000, PWMPOL    ; ch4 and ch5 start HIGH
            MOVB  #%00000000, PWMCLK    ; ch4 and ch5 use clock A
            MOVB  #%00000011, PWMPRCLK  ; clock A = bus / 8 = 250 kHz

            CLR   PWMCNT4
            MOVB  #250, PWMPER4     ; 1 kHz
            MOVB  #125, PWMDTY4     ; 50 %

            CLR   PWMCNT5
            MOVB  #50, PWMPER5      ; 5 kHz
            MOVB  #25, PWMDTY5      ; 50 %



;------------------------------------------------------------------------------
;  5) INTERRUPTS : IRQ (PB1)  +  MCCNT
;     MCCNT : 62500 x 16 = 1,000,000 cycles = 0.5 s at 2 MHz
;------------------------------------------------------------------------------

            MOVB  #$C0, INTCR       ; IRQ enabled, falling edge

            MOVB  #$C7, MCCTL       ; MCZI, MODMC, MCEN, prescaler 16
            MOVW  #62500, MCCNT     ; interrupt every 0.5 s

            CLI                     ; enable maskable interrupts



;------------------------------------------------------------------------------
;  6) LCD INITIALIZATION + WELCOME MESSAGE (5 s, timed by MCCNT)
;------------------------------------------------------------------------------

            JSR   LCDINIT

            LDAA  #$80              ; line 1 , position 1
            JSR   SENDINST
            LDY   #MSG_TRAFFIC
            JSR   PUTSTR8

            LDAA  #$C0              ; line 2 , position 1
            JSR   SENDINST
            LDY   #MSG_CONTROL
            JSR   PUTSTR8

            MOVB  #5, TIMELEFT      ; 5 seconds
            JSR   RESTARTTMR        ; start counting full seconds from now

WAIT5       TST   TICK              ; set every 1 s by the ISR
            BEQ   WAIT5
            CLR   TICK
            DEC   TIMELEFT          ; one second less
            BNE   WAIT5



;==============================================================================
;                              MAIN CYCLE
;==============================================================================
;
;   every cycle :  [emergency?] -> [pedestrian?] -> decide road
;                  -> GREEN (TGREEN) -> YELLOW (3 s) -> ALL RED (2 s)
;
;==============================================================================

MAINCYCLE:

            TST   EMERG             ; emergency waiting from last cycle ?
            BNE   EMERGCYCLE

            TST   PEDREQ            ; pedestrian waiting ?
            BEQ   NORMAL

            JSR   PEDCROSS          ; all red 8 s + 1 kHz buzzer
            BRA   MAINCYCLE         ; re-check emergency after crossing


NORMAL:
            JSR   DECIDE            ; read densities, choose road, TGREEN
            BRA   RUNCYCLE


EMERGCYCLE:
            CLR   EMERG             ; emergency served now
            MOVB  #ROADA, ACTIVE    ; emergency is always on road A
            JSR   STREAKUPD
            MOVB  #EMERG_T, TGREEN  ; road A green for 8 s


RUNCYCLE:

            ; ---------- GREEN phase ----------
            JSR   SETGREEN
            LDAA  TGREEN
            JSR   RUNPHASE

            ; ---------- YELLOW phase (3 s) ----------
            JSR   SETYELLOW
            LDAA  #YELLOW_T
            JSR   RUNPHASE

            ; ---------- ALL RED phase (2 s) ----------
            JSR   SETRED
            LDAA  #RED_T
            JSR   RUNPHASE

            BRA   MAINCYCLE         ; new densities, new cycle



;==============================================================================
;                    DECIDE : WHICH ROAD GETS THE GREEN ?
;==============================================================================
;   1. read both potentiometers
;   2. DENSA >= DENSB -> road A , else road B   (equal -> A has priority)
;   3. a road cannot get more than 2 successive greens
;   4. TGREEN = 5 + DENSITY * 10 / 255          (5 s .. 15 s)
;==============================================================================

DECIDE:
            JSR   READDENS

            LDAA  DENSA
            CMPA  DENSB
            BHS   PICKA             ; unsigned : DENSA >= DENSB

            MOVB  #ROADB, ACTIVE
            BRA   CHKSTREAK

PICKA       MOVB  #ROADA, ACTIVE

CHKSTREAK   LDAA  ACTIVE
            CMPA  LASTROAD
            BNE   STREAKOK          ; different road -> allowed

            LDAA  STREAK
            CMPA  #2
            BLO   STREAKOK          ; less than 2 greens -> allowed

            LDAA  ACTIVE            ; already 2 greens -> give the other road
            EORA  #1                ; A (0) <-> B (1)
            STAA  ACTIVE

STREAKOK    JSR   STREAKUPD

            LDAA  ACTIVE
            BNE   TG_B
            LDAA  DENSA             ; density of the served road
            BRA   TG_CALC
TG_B        LDAA  DENSB

TG_CALC     LDAB  #10
            MUL                     ; D = DENSITY * 10
            LDX   #255
            IDIV                    ; X = (DENSITY * 10) / 255   (0..10)
            TFR   X, B
            ADDB  #5                ; + 5 s
            STAB  TGREEN

            RTS

;  ---------------------------  END OF PART 1  ---------------------------


;==============================================================================
;  PART 2 : LIGHTS , PHASE TIMING , PEDESTRIANS
;==============================================================================



;------------------------------------------------------------------------------
;  STREAKUPD : count successive green phases of the same road
;------------------------------------------------------------------------------

STREAKUPD:
            LDAA  ACTIVE
            CMPA  LASTROAD
            BEQ   SAMEROAD

            STAA  LASTROAD          ; new road -> streak restarts at 1
            MOVB  #1, STREAK
            RTS

SAMEROAD    INC   STREAK            ; same road again
            RTS



;==============================================================================
;                    LIGHT PATTERNS FOR EACH PHASE
;==============================================================================

SETGREEN:
            MOVB  #PH_GREEN, PHASE
            LDAA  ACTIVE
            BNE   SG_B

            MOVB  #A_GRN_B_RED, PORTA
            MOVB  #'G', STATEA
            MOVB  #'R', STATEB
            RTS

SG_B        MOVB  #B_GRN_A_RED, PORTA
            MOVB  #'R', STATEA
            MOVB  #'G', STATEB
            RTS



SETYELLOW:
            MOVB  #PH_YELLOW, PHASE
            LDAA  ACTIVE
            BNE   SY_B

            MOVB  #A_YEL_B_RED, PORTA
            MOVB  #'Y', STATEA
            MOVB  #'R', STATEB
            RTS

SY_B        MOVB  #B_YEL_A_RED, PORTA
            MOVB  #'R', STATEA
            MOVB  #'Y', STATEB
            RTS



SETRED:
            MOVB  #PH_RED, PHASE
            MOVB  #ALL_RED, PORTA
            MOVB  #'R', STATEA
            MOVB  #'R', STATEB
            RTS



;==============================================================================
;   RUNPHASE : keep the current lights for A seconds (timed by MCCNT)
;   input : A = duration in seconds
;   the ISR only sets TICK every 1 s ; TIMELEFT is decremented here
;==============================================================================

RUNPHASE:
            STAA  TIMELEFT          ; duration of this phase
            JSR   RESTARTTMR        ; start a full new second

RP_SHOW     JSR   SHOWSTATE         ; refresh LCD (e.g. "A:G 14s" / "B:R")

RP_WAIT     JSR   CHKPED            ; DIP1 / DIP4 ?
            JSR   CHKEMERG          ; PB1 (IRQ flag) ?

            TST   TIMELEFT          ; phase finished ? (emergency on B)
            BEQ   RP_DONE

            TST   TICK              ; one more second passed ?
            BEQ   RP_WAIT

            CLR   TICK
            DEC   TIMELEFT          ; one second less in this phase
            BEQ   RP_DONE

            JSR   HEAVYCHK          ; bonus : re-read pots every second
            BRA   RP_SHOW           ; show the new remaining time

RP_DONE     RTS



;------------------------------------------------------------------------------
;  RESTARTTMR : start counting a fresh second
;------------------------------------------------------------------------------

RESTARTTMR:
            MOVB  #2, HALFSEC       ; 2 x 0.5 s before the next TICK
            CLR   TICK              ; forget an old TICK
            RTS



;==============================================================================
;                    PEDESTRIAN REQUEST  (DIP1 / DIP4)
;==============================================================================

CHKPED:
            BRSET PORTB, #%00000001, CP_B   ; DIP1 OFF -> check DIP4
            MOVB  #1, PEDREQ                ; road A request
            BCLR  PORTB, #%00010000         ; LED1 ON (request noted)

CP_B        BRSET PORTB, #%00001000, CP_OUT ; DIP4 OFF -> nothing
            MOVB  #1, PEDREQ                ; road B request
            BCLR  PORTB, #%10000000         ; LED4 ON (request noted)

CP_OUT      RTS



;------------------------------------------------------------------------------
;  PEDCROSS : all red 8 s + 1 kHz tone, only after a complete G -> Y -> R cycle
;------------------------------------------------------------------------------

PEDCROSS:
            MOVB  #ALL_RED, PORTA   ; red on both roads
            MOVB  #'R', STATEA
            MOVB  #'R', STATEB

            LDAA  #$80
            JSR   SENDINST
            LDY   #MSG_CROSS
            JSR   PUTSTR8

            LDAA  #$C0
            JSR   SENDINST
            LDY   #MSG_ALLRED
            JSR   PUTSTR8

            BCLR  PWME, #PWM5_BIT   ; stop heavy-traffic beep if any
            BSET  PWME, #PWM4_BIT   ; 1 kHz , 50 % tone ON

            JSR   DELAY8S           ; 8 s pedestrian crossing

            BCLR  PWME, #PWM4_BIT   ; tone OFF

            CLR   PEDREQ            ; request served
            MOVB  #$F0, PORTB       ; request LEDs OFF
            RTS

;  ---------------------------  END OF PART 2  ---------------------------


;==============================================================================
;  PART 3 : EMERGENCY , HEAVY TRAFFIC , POTENTIOMETERS , LCD STATE
;==============================================================================



;==============================================================================
;                    EMERGENCY  (flag set by the IRQ ISR)
;==============================================================================
;   road A green  : add 8 s to its green time
;   road B green  : end B green now -> B yellow 3 s -> red 2 s
;                   then MAINCYCLE gives road A green 8 s
;   yellow / red  : already safe -> wait, road A green 8 s after this cycle
;==============================================================================

CHKEMERG:
            TST   EMERG
            BEQ   CE_OUT            ; no emergency

            LDAA  PHASE
            CMPA  #PH_GREEN
            BNE   CE_OUT            ; yellow / red : keep it pending

            LDAA  ACTIVE
            BNE   CE_B

            LDAA  TIMELEFT
            ADDA  #EMERG_T
            STAA  TIMELEFT
            CLR   EMERG             ; emergency fully served
            JSR   SHOWSTATE         ; show the new time immediately
            RTS

CE_B        CLR   TIMELEFT          ; B green ends now , EMERG stays 1
CE_OUT      RTS



;==============================================================================
;          BONUS : HEAVY TRAFFIC  (DENSA >= 230 AND DENSB >= 230)
;==============================================================================

HEAVYCHK:
            JSR   READDENS

            LDAA  DENSA
            CMPA  #HEAVY_LVL
            BLO   NOTHEAVY

            LDAA  DENSB
            CMPA  #HEAVY_LVL
            BLO   NOTHEAVY

            MOVB  #1, HEAVY         ; both roads congested
            LDAA  PWME
            EORA  #PWM5_BIT         ; 5 kHz ON 1 s / OFF 1 s
            STAA  PWME
            RTS

NOTHEAVY    CLR   HEAVY             ; congestion over
            BCLR  PWME, #PWM5_BIT   ; buzzer OFF
            RTS



;==============================================================================
;                    READDENS : read both potentiometers
;   writing ATD0CTL5 starts a new conversion and clears SCF
;==============================================================================

READDENS:
            MOVB  #%10000101, ATD0CTL5      ; right just., unsigned, AN5
            BRCLR ATD0STAT0, #$80, *        ; wait SCF
            MOVB  ATD0DR0L, DENSA           ; road A density

            MOVB  #%10000011, ATD0CTL5      ; right just., unsigned, AN3
            BRCLR ATD0STAT0, #$80, *        ; wait SCF
            MOVB  ATD0DR0L, DENSB           ; road B density

            RTS



;==============================================================================
;                    LCD DISPLAY OF THE TRAFFIC STATE
;==============================================================================
;   normal :   A:G 14s          A:R
;              B:R              B:G 9s
;   bonus  :   HEAVY
;              TRAFFIC
;==============================================================================

SHOWSTATE:
            TST   HEAVY
            BEQ   SS_NORMAL

            ; ---------- heavy traffic message ----------
            LDAA  #$80
            JSR   SENDINST
            LDY   #MSG_HEAVY
            JSR   PUTSTR8

            LDAA  #$C0
            JSR   SENDINST
            LDY   #MSG_TRAFFIC
            JSR   PUTSTR8
            RTS


SS_NORMAL:
            ; ---------- line 1 : road A ----------
            LDAA  #$80
            JSR   SENDINST

            LDAA  #'A'
            LDAB  STATEA
            JSR   PUTROAD

            LDAA  ACTIVE
            CMPA  #ROADA
            BNE   SS_A_NO

            JSR   PUTTIME
            BRA   SS_LINE2

SS_A_NO     JSR   PUTBLANK          ; erase old time


            ; ---------- line 2 : road B ----------
SS_LINE2    LDAA  #$C0
            JSR   SENDINST

            LDAA  #'B'
            LDAB  STATEB
            JSR   PUTROAD

            LDAA  ACTIVE
            CMPA  #ROADB
            BNE   SS_B_NO

            JSR   PUTTIME
            RTS

SS_B_NO     JSR   PUTBLANK
            RTS

;  ---------------------------  END OF PART 3  ---------------------------


;==============================================================================
;  PART 4 : LCD PRINTING , DELAYS , INTERRUPTS , VECTORS
;==============================================================================



;------------------------------------------------------------------------------
;  PUTROAD : print "A:G"   (A = road letter , B = state letter)
;------------------------------------------------------------------------------

PUTROAD:
            PSHB                    ; SENDDATA destroys B -> save state
            JSR   SENDDATA          ; road letter
            LDAA  #':'
            JSR   SENDDATA
            PULA                    ; state letter
            JSR   SENDDATA
            RTS



;------------------------------------------------------------------------------
;  PUTTIME : print " 14s  "  (TIMELEFT in decimal ASCII)
;------------------------------------------------------------------------------

PUTTIME:
            LDAA  #$20              ; space
            JSR   SENDDATA

            LDAB  TIMELEFT
            CLRA                    ; D = TIMELEFT
            LDX   #10
            IDIV                    ; X = tens , D = ones
            PSHD                    ; save ones

            TFR   X, A
            TSTA
            BEQ   PT_ONES           ; no leading zero ("9s" not "09s")
            ADDA  #48               ; tens -> ASCII
            JSR   SENDDATA

PT_ONES     PULD
            TFR   D, A
            ADDA  #48               ; ones -> ASCII
            JSR   SENDDATA

            LDAA  #'s'
            JSR   SENDDATA

            LDAA  #$20              ; 2 spaces erase older longer text
            JSR   SENDDATA
            LDAA  #$20
            JSR   SENDDATA
            RTS



;------------------------------------------------------------------------------
;  PUTBLANK : print 6 spaces (erase the time of the road that is red)
;------------------------------------------------------------------------------

PUTBLANK:
            MOVB  #6, CHARCNT
PB_LOOP     LDAA  #$20
            JSR   SENDDATA
            DEC   CHARCNT
            BNE   PB_LOOP
            RTS



;------------------------------------------------------------------------------
;  PUTSTR8 : print 8 characters starting at address Y
;------------------------------------------------------------------------------

PUTSTR8:
            MOVB  #8, CHARCNT
PS_LOOP     LDAA  1, Y+
            JSR   SENDDATA
            DEC   CHARCNT
            BNE   PS_LOOP
            RTS



;==============================================================================
;                    LCD DRIVER  (4-bit mode)
;   byte sent through SPI : EN RS x x D7 D6 D5 D4
;==============================================================================

LCDINIT:
            JSR   DELAY40           ; power-up wait (> 40 ms)
            JSR   DELAY40
            JSR   DELAY40

            LDAA  #$33              ; reset sequence
            JSR   SENDINST
            LDAA  #$32              ; -> 4-bit mode
            JSR   SENDINST
            LDAA  #$28              ; 4-bit , 2 lines , 5x8
            JSR   SENDINST
            LDAA  #$08              ; display OFF
            JSR   SENDINST
            LDAA  #$01              ; clear display
            JSR   SENDINST
            LDAA  #$06              ; cursor moves right
            JSR   SENDINST
            LDAA  #$0C              ; display ON , cursor OFF
            JSR   SENDINST
            RTS



;------------------------------------------------------------------------------
;  SENDINST : send instruction in A   (RS = 0)
;------------------------------------------------------------------------------

SENDINST:
            TAB                     ; save byte

            RORA                    ; high nibble -> low nibble
            RORA
            RORA
            RORA
            ORAA  #%10000000        ; EN = 1
            ANDA  #%10001111        ; RS = 0
            JSR   SENDSPI
            ANDA  #%00001111        ; EN = 0 -> LCD latches nibble
            JSR   SENDSPI
            JSR   LCDDLY

            TBA                     ; low nibble
            ORAA  #%10000000
            ANDA  #%10001111
            JSR   SENDSPI
            ANDA  #%00001111
            JSR   SENDSPI
            JSR   LCDDLY
            RTS



;------------------------------------------------------------------------------
;  SENDDATA : send character in A   (RS = 1)
;------------------------------------------------------------------------------

SENDDATA:
            TAB

            RORA
            RORA
            RORA
            RORA
            ORAA  #%11000000        ; EN = 1 , RS = 1
            ANDA  #%11001111
            JSR   SENDSPI
            ANDA  #%01001111        ; EN = 0 , RS = 1
            JSR   SENDSPI
            JSR   LCDDLY

            TBA
            ORAA  #%11000000
            ANDA  #%11001111
            JSR   SENDSPI
            ANDA  #%01001111
            JSR   SENDSPI
            JSR   LCDDLY
            RTS



;------------------------------------------------------------------------------
;  SENDSPI : wait SPTEF then write the byte to SPI0DR
;------------------------------------------------------------------------------

SENDSPI:
            BRCLR SPI0SR, #$20, *
            STAA  SPI0DR
            RTS



;==============================================================================
;                    SOFTWARE DELAYS  (19 cycles = 9.5 us per loop)
;   one shared loop , only the X value changes
;==============================================================================

LCDDLY      LDX   #526              ; 526   x 9.5 us =   5 ms (LCD nibble)
            BRA   DELAYX

DELAY40     LDX   #4210             ; 4210  x 9.5 us =  40 ms
            BRA   DELAYX

DELAY500    LDX   #52631            ; 52631 x 9.5 us = 500 ms

DELAYX      PSHB
            PULB
            PSHB
            PULB
            PSHB
            PULB
            DEX
            BNE   DELAYX
            RTS



;------------------------------------------------------------------------------
;  DELAY8S : 16 x 500 ms = 8 s   (pedestrian crossing)
;------------------------------------------------------------------------------

DELAY8S:
            MOVB  #16, DCOUNT
D8_LOOP     JSR   DELAY500
            DEC   DCOUNT
            BNE   D8_LOOP
            RTS



;==============================================================================
;                    MCCNT ISR  (every 0.5 s)
;   only TICK is set every 1 s ; the main program counts the seconds
;==============================================================================

MyISR:
            MOVB  #$80, MCFLG       ; clear MCZF
            MOVW  #62500, MCCNT     ; next 0.5 s

            CLR   IRQLOCK           ; PB1 can be accepted again

            DEC   HALFSEC
            BNE   ISR_OUT           ; only 0.5 s passed

            MOVB  #2, HALFSEC       ; 1 full second passed
            MOVB  #1, TICK

ISR_OUT     RTI



;==============================================================================
;                    IRQ ISR  (PB1 = emergency on road A)
;   only a flag is set ; the main program decides what to do
;==============================================================================

EXTISR:
            TST   IRQLOCK           ; ignore bounces of the same press
            BNE   EXT_OUT

            MOVB  #1, EMERG
            MOVB  #1, IRQLOCK

EXT_OUT     RTI



;==============================================================================
;                    LCD MESSAGES  (8 characters each)
;==============================================================================

MSG_TRAFFIC DC.B  'TRAFFIC '
MSG_CONTROL DC.B  'CONTROL '
MSG_HEAVY   DC.B  'HEAVY   '
MSG_CROSS   DC.B  'CROSSING'
MSG_ALLRED  DC.B  'ALL RED '



;**************************************************************
;*                 Interrupt Vectors                          *
;**************************************************************

            ORG   $FFCA
            DC.W  MyISR             ; MCCNT underflow

            ORG   $FFF2
            DC.W  EXTISR            ; IRQ (PB1)

            ORG   $FFFE
            DC.W  Entry             ; Reset Vector

;  ---------------------------  END OF PART 4  ---------------------------

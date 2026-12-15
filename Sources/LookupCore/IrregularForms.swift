/// Base forms of irregular English verbs and nouns. macOS finds most base forms by itself but
/// misses some common ones: it gives "brake" for "broke" and nothing for "fell".
enum IrregularForms {
    /// The base form of `word`, in lower case, or nil when the word is regular or already in base form.
    /// Several when the form is shared, as "lay" of "lie" and "wound" of "wind".
    static func baseForms(of word: String) -> [String] { bases[word] ?? [] }

    private static let bases: [String: [String]] = {
        var bases: [String: [String]] = [:]
        for line in table.split(separator: "\n") {
            let forms = line.split(separator: " ").map(String.init)
            for form in forms.dropFirst() { bases[form, default: []].append(forms[0]) }
        }
        return bases
    }()

    /// Base form first, then its other irregular forms.
    private static let table = """
        be am is are was were been being
        have has had
        do does did done
        go goes went gone
        arise arose arisen
        awake awoke awoken
        bear bore borne born
        beat beaten
        become became
        begin began begun
        bend bent
        bind bound
        bite bit bitten
        bleed bled
        blow blew blown
        break broke broken
        breed bred
        bring brought
        build built
        burn burnt
        buy bought
        catch caught
        choose chose chosen
        cling clung
        come came
        creep crept
        deal dealt
        dig dug
        draw drew drawn
        dream dreamt
        drink drank drunk
        drive drove driven
        dwell dwelt
        eat ate eaten
        fall fell fallen
        feed fed
        feel felt
        fight fought
        find found
        flee fled
        fling flung
        fly flew flown
        forbid forbade forbidden
        foresee foresaw foreseen
        forget forgot forgotten
        forgive forgave forgiven
        freeze froze frozen
        get got gotten
        give gave given
        grind ground
        grow grew grown
        hang hung
        hear heard
        hide hid hidden
        hold held
        keep kept
        kneel knelt
        know knew known
        lay laid
        lead led
        lean leant
        leap leapt
        learn learnt
        leave left
        lend lent
        lie lay lain lying
        light lit
        lose lost
        make made
        mean meant
        meet met
        mislead misled
        mistake mistook mistaken
        misunderstand misunderstood
        mow mown
        overcome overcame
        overdo overdid overdone
        overhear overheard
        oversee oversaw overseen
        overtake overtook overtaken
        overthrow overthrew overthrown
        pay paid
        prove proven
        rebuild rebuilt
        ride rode ridden
        ring rang rung
        rise rose risen
        run ran
        say said
        see saw seen
        seek sought
        sell sold
        send sent
        sew sewn
        shake shook shaken
        shear shorn
        shine shone
        shoot shot
        show shown
        shrink shrank shrunk
        sing sang sung
        sink sank sunk
        sit sat
        sleep slept
        slide slid
        sling slung
        smell smelt
        sow sown
        speak spoke spoken
        speed sped
        spell spelt
        spend spent
        spill spilt
        spin spun
        spit spat
        spoil spoilt
        spring sprang sprung
        stand stood
        steal stole stolen
        stick stuck
        sting stung
        stink stank stunk
        stride strode
        strike struck stricken
        string strung
        strive strove striven
        swear swore sworn
        sweep swept
        swell swollen
        swim swam swum
        swing swung
        take took taken
        teach taught
        tear tore torn
        tell told
        think thought
        throw threw thrown
        undergo underwent undergone
        understand understood
        undertake undertook undertaken
        undo undid undone
        uphold upheld
        wake woke woken
        wear wore worn
        weave wove woven
        weep wept
        win won
        wind wound
        withdraw withdrew withdrawn
        withhold withheld
        withstand withstood
        wring wrung
        write wrote written
        child children
        die dice
        foot feet
        goose geese
        half halves
        knife knives
        leaf leaves
        life lives
        loaf loaves
        man men
        mouse mice
        person people
        shelf shelves
        thief thieves
        tooth teeth
        wife wives
        wolf wolves
        woman women
        good better best
        bad worse worst
        far further furthest farther farthest
        """
}
